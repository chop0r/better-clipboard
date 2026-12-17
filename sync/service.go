package main

import (
	"bufio"
	"context"
	"crypto/tls"
	"encoding/json"
	"errors"
	"io"
	"net"
	"os"
	"path/filepath"
	"sync"
	"time"
)

type serviceCommand struct {
	Type, Mode, ID   string
	Approved, Paused bool
	Clipboard, Files *bool    `json:",omitempty"`
	Kind             string
	Data             []byte
	Paths            []string `json:",omitempty"`
	TransferID       string   `json:",omitempty"`
}

type serviceEvent struct {
	Type                             string
	ID, Name, Mode, Code, Text, Kind string   `json:",omitempty"`
	Data                             []byte   `json:",omitempty"`
	Trusted, Connected               bool
	Paused                           bool     `json:",omitempty"`
	SupportsFiles                    bool     `json:",omitempty"`
	Apply                            bool
	TransferID                       string   `json:",omitempty"`
	ReplacesID                       string   `json:",omitempty"`
	Direction                        string   `json:",omitempty"`
	State                            string   `json:",omitempty"`
	Title                            string   `json:",omitempty"`
	ItemCount                        int      `json:",omitempty"`
	TransferredBytes                 int64    `json:",omitempty"`
	TotalBytes                       int64    `json:",omitempty"`
	SpeedBytesPerSec                 int64    `json:",omitempty"`
	RemainingSeconds                 int64    `json:",omitempty"`
	CanCancel                        bool     `json:",omitempty"`
	CanRetry                         bool     `json:",omitempty"`
	Paths                            []string `json:",omitempty"`
}

// One service instance belongs to one app process. The caller must exclusively
// own its private state directory for the lifetime of the service.
type deviceService struct {
	mu                  sync.Mutex
	dir, name, id, mode string
	clipboardEnabled    bool
	filesEnabled        bool
	cert                tls.Certificate
	trusted             map[string]trustedDevice
	nearby              map[string]nearbyDevice
	peers               map[string]*pairedSession
	peerDone            map[string]chan struct{}
	dialing             map[string]bool
	eagerConnect        map[string]bool
	rebrowse            chan struct{}
	pending             map[string]chan bool
	outgoing            map[string]*outgoingTransfer
	incoming            map[string]*incomingTransfer
	retrySpecs          map[string]retrySpec
	retryOrder          []string
	protectedReady      map[string]bool
	allowPair           bool
	clock               uint64
	latest              itemVersion
	ctx                 context.Context
	cancel              context.CancelFunc
	listener            net.Listener
	emit                func(serviceEvent)
	slots               chan struct{}
	transferSlots       chan struct{}
}

func newDeviceService(dir, name string, emit func(serviceEvent)) (*deviceService, error) {
	identity, e := loadPersistentIdentity(dir)
	if e != nil {
		return nil, e
	}
	cert, e := identity.certificate()
	if e != nil {
		return nil, e
	}
	trusted, e := loadTrustedDevices(dir)
	if e != nil {
		return nil, e
	}
	service := &deviceService{
		dir:              dir,
		name:             safeDeviceName(name),
		id:               publicKeyID(cert.Leaf.RawSubjectPublicKeyInfo),
		mode:             "offline",
		clipboardEnabled: true,
		filesEnabled:     false,
		cert:             cert,
		trusted:          trusted,
		nearby:           map[string]nearbyDevice{},
		peers:            map[string]*pairedSession{},
		peerDone:         map[string]chan struct{}{},
		dialing:          map[string]bool{},
		eagerConnect:     map[string]bool{},
		rebrowse:         make(chan struct{}, 1),
		pending:          map[string]chan bool{},
		outgoing:         map[string]*outgoingTransfer{},
		incoming:         map[string]*incomingTransfer{},
		retrySpecs:       map[string]retrySpec{},
		protectedReady:   map[string]bool{},
		emit:             emit,
		slots:            make(chan struct{}, 4),
		transferSlots:    make(chan struct{}, 2),
	}
	if e := readPrivateJSON(filepath.Join(dir, "clock.json"), &service.clock); e != nil && !os.IsNotExist(e) {
		return nil, e
	}
	if service.clock > 1<<62 {
		return nil, errors.New("invalid clipboard clock")
	}
	service.latest = itemVersion{Counter: service.clock, Origin: "~"}
	return service, nil
}

type itemVersion struct {
	Counter uint64
	Origin  string
}

func (v itemVersion) newer(other itemVersion) bool {
	return v.Counter > other.Counter || v.Counter == other.Counter && v.Origin > other.Origin
}

// Persist the Lamport high-water mark so a restarted device cannot reuse older
// versions. Names/IPs and wall-clock changes do not decide simultaneous copies.
func (s *deviceService) saveClock() error {
	file, err := writePrivateTemp(s.dir, s.clock)
	if err != nil {
		return err
	}
	defer os.Remove(file)
	return os.Rename(file, filepath.Join(s.dir, "clock.json"))
}

func (s *deviceService) error(e error) {
	if e != nil {
		s.emit(serviceEvent{Type: "error", Text: e.Error()})
	}
}

func (s *deviceService) setMode(mode string) error {
	if mode != "offline" && mode != "manual" && mode != "online" {
		return errors.New("unknown clipboard mode")
	}
	s.mu.Lock()
	if mode == s.mode {
		s.mu.Unlock()
		return nil
	}
	s.mode = mode
	if mode == "offline" {
		if s.cancel != nil {
			s.cancel()
			s.cancel = nil
		}
		if s.listener != nil {
			s.listener.Close()
			s.listener = nil
		}
		for _, peer := range s.peers {
			closeSessionConnection(peer.conn)
		}
		s.nearby = map[string]nearbyDevice{}
		s.mu.Unlock()
		s.abortIncomingForPeer("", "cancelled")
		s.emit(serviceEvent{Type: "mode", Mode: mode})
		return nil
	}
	if s.cancel != nil {
		s.mu.Unlock()
		s.emit(serviceEvent{Type: "mode", Mode: mode})
		return nil
	}
	listener, e := net.Listen("tcp4", "0.0.0.0:0")
	if e != nil {
		s.mode = "offline"
		s.mu.Unlock()
		return e
	}
	ctx, cancel := context.WithCancel(context.Background())
	s.ctx = ctx
	s.cancel = cancel
	s.listener = listener
	port := listener.Addr().(*net.TCPAddr).Port
	s.mu.Unlock()
	s.emit(serviceEvent{Type: "mode", Mode: mode})
	go discoverDevices(ctx, s.id, s.name, port, s.rebrowse, func(device nearbyDevice) {
		s.mu.Lock()
		if s.ctx != ctx || s.mode == "offline" {
			s.mu.Unlock()
			return
		}
		if len(s.nearby) >= 128 {
			if _, exists := s.nearby[device.ID]; !exists {
				s.mu.Unlock()
				return
			}
		}
		s.nearby[device.ID] = device
		td, known := s.trusted[device.ID]
		peer, connected := s.peers[device.ID]
		supportsFiles := connected && peer.supportsFiles
		shouldDial := known && !td.Paused && !connected && !s.dialing[device.ID] && (s.id < device.ID || s.eagerConnect[device.ID])
		if shouldDial {
			delete(s.eagerConnect, device.ID)
		}
		s.mu.Unlock()
		s.emit(serviceEvent{Type: "device", ID: device.ID, Name: device.Name, Trusted: known, Connected: connected, Paused: td.Paused, SupportsFiles: supportsFiles})
		if shouldDial {
			s.connect(ctx, device)
		}
	}, s.error)
	go s.accept(ctx, listener)
	go func() {
		ticker := time.NewTicker(3 * time.Second)
		defer ticker.Stop()
		pruneTicks := 0
		for {
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
				s.reconnect(ctx)
				pruneTicks++
				if pruneTicks >= 100 {
					pruneTicks = 0
					_ = pruneReadyCache(s.transferCacheDir(), 0, s.copyProtectedDirs())
				}
			}
		}
	}()
	return nil
}

func (s *deviceService) reconnect(ctx context.Context) {
	s.mu.Lock()
	if s.ctx != ctx || s.mode == "offline" {
		s.mu.Unlock()
		return
	}
	var candidates []nearbyDevice
	var expired []serviceEvent
	for id, device := range s.nearby {
		if time.Now().After(device.Expires) {
			delete(s.nearby, id)
			td, trusted := s.trusted[id]
			peer := s.peers[id]
			expired = append(expired, serviceEvent{
				Type:          "device_gone",
				ID:            id,
				Name:          device.Name,
				Trusted:       trusted,
				Connected:     peer != nil,
				Paused:        td.Paused,
				SupportsFiles: peer != nil && peer.supportsFiles,
			})
			continue
		}
		if td, ok := s.trusted[id]; ok && !td.Paused && s.id < id && s.peers[id] == nil && !s.dialing[id] {
			candidates = append(candidates, device)
		}
	}
	s.mu.Unlock()
	for _, event := range expired {
		s.emit(event)
	}
	for _, device := range candidates {
		s.connect(ctx, device)
	}
}

func (s *deviceService) accept(ctx context.Context, listener net.Listener) {
	for {
		raw, e := listener.Accept()
		if e != nil {
			return
		}
		address, ok := raw.RemoteAddr().(*net.TCPAddr)
		if !ok || !validIP(address.IP) {
			raw.Close()
			continue
		}
		select {
		case s.slots <- struct{}{}:
			go func() {
				defer func() { <-s.slots }()
				s.attach(ctx, tls.Server(raw, sessionTLSConfig(s.cert, true)), false, "")
			}()
		default:
			raw.Close()
		}
	}
}

func (s *deviceService) connect(ctx context.Context, device nearbyDevice) {
	s.mu.Lock()
	if td, ok := s.trusted[device.ID]; ok && td.Paused {
		s.mu.Unlock()
		return
	}
	if s.mode == "offline" || s.ctx != ctx || s.dialing[device.ID] || s.peers[device.ID] != nil {
		s.mu.Unlock()
		return
	}
	select {
	case s.slots <- struct{}{}:
	default:
		s.mu.Unlock()
		return
	}
	s.dialing[device.ID] = true
	s.mu.Unlock()
	go func() {
		defer func() { <-s.slots }()
		defer func() { s.mu.Lock(); delete(s.dialing, device.ID); s.mu.Unlock() }()
		raw, e := dialDiscoveredDevice(ctx, device)
		if e != nil {
			s.error(e)
			return
		}
		s.attach(ctx, tls.Client(raw, sessionTLSConfig(s.cert, false)), true, device.ID)
	}()
}

func dialDiscoveredDevice(ctx context.Context, device nearbyDevice) (net.Conn, error) {
	addresses := device.Addresses
	if len(addresses) == 0 {
		addresses = []string{device.Address}
	}
	dialContext, cancel := context.WithTimeout(ctx, 8*time.Second)
	defer cancel()
	var last error = errors.New("no usable device address")
	for index, address := range addresses {
		if index >= 8 {
			break
		}
		if _, err := localAddress(address); err != nil {
			last = err
			continue
		}
		conn, err := (&net.Dialer{Timeout: time.Second}).DialContext(dialContext, "tcp4", address)
		if err == nil {
			return conn, nil
		}
		last = err
		if dialContext.Err() != nil {
			break
		}
	}
	return nil, last
}

func (s *deviceService) attach(ctx context.Context, conn *tls.Conn, client bool, id string) {
	stopClose := context.AfterFunc(ctx, func() { closeSessionConnection(conn) })
	defer stopClose()
	s.mu.Lock()
	trust := make(map[string]trustedDevice, len(s.trusted))
	for id, peer := range s.trusted {
		trust[id] = peer
	}
	s.mu.Unlock()
	session, e := negotiateSession(conn, client, id, s.name, trust, func(peer trustedDevice, code string) bool {
		s.mu.Lock()
		if !s.allowPair || s.ctx != ctx || s.mode == "offline" || s.pending[peer.ID] != nil {
			s.mu.Unlock()
			return false
		}
		answer := make(chan bool, 1)
		s.pending[peer.ID] = answer
		s.mu.Unlock()
		defer func() {
			s.mu.Lock()
			if s.pending[peer.ID] == answer {
				delete(s.pending, peer.ID)
			}
			s.mu.Unlock()
		}()
		s.emit(serviceEvent{Type: "pairing", ID: peer.ID, Name: peer.Name, Code: code})
		timer := time.NewTimer(80 * time.Second)
		defer timer.Stop()
		select {
		case accepted := <-answer:
			return accepted
		case <-ctx.Done():
			return false
		case <-timer.C:
			return false
		}
	}, func(peer trustedDevice) error {
		s.mu.Lock()
		defer s.mu.Unlock()
		if s.ctx != ctx || s.mode == "offline" {
			return errors.New("pairing cancelled")
		}
		next := make(map[string]trustedDevice, len(s.trusted)+1)
		for id, existing := range s.trusted {
			next[id] = existing
		}
		if prev, ok := s.trusted[peer.ID]; ok {
			peer.Paused = prev.Paused
		}
		next[peer.ID] = peer
		if e := saveTrustedDevices(s.dir, next); e != nil {
			return e
		}
		s.trusted = next
		return nil
	})
	if e != nil {
		if ctx.Err() == nil {
			s.error(e)
		}
		return
	}
	s.mu.Lock()
	td, ok := s.trusted[session.peer.ID]
	if !ok || td.Paused || s.ctx != ctx || s.mode == "offline" || s.peers[session.peer.ID] != nil {
		s.mu.Unlock()
		closeSessionConnection(session.conn)
		return
	}
	sessionDone := make(chan struct{})
	s.peers[session.peer.ID] = session
	s.peerDone[session.peer.ID] = sessionDone
	s.mu.Unlock()
	s.emit(serviceEvent{
		Type:          "connected",
		ID:            session.peer.ID,
		Name:          session.peer.Name,
		Trusted:       true,
		Connected:     true,
		Paused:        false,
		SupportsFiles: session.supportsFiles,
	})
	defer func() {
		close(sessionDone)
		closeSessionConnection(session.conn)
		s.abortIncomingForPeer(session.peer.ID, "connection_lost")
		s.mu.Lock()
		if s.peers[session.peer.ID] == session {
			delete(s.peers, session.peer.ID)
			delete(s.peerDone, session.peer.ID)
		}
		currentTD, stillTrusted := s.trusted[session.peer.ID]
		s.mu.Unlock()
		s.emit(serviceEvent{
			Type:    "disconnected",
			ID:      session.peer.ID,
			Name:    session.peer.Name,
			Trusted: stillTrusted,
			Paused:  currentTD.Paused,
		})
	}()
	for {
		frame, e := session.receiveAnyFrame()
		if e != nil {
			return
		}
		if frame.Type != "item" {
			s.handleIncomingFileFrame(ctx, session, frame)
			continue
		}
		s.mu.Lock()
		td, trusted := s.trusted[session.peer.ID]
		active := s.mode != "offline" && s.ctx == ctx && !td.Paused
		clipOn := s.clipboardEnabled
		version := itemVersion{Counter: frame.Counter, Origin: session.peer.ID}
		apply := active && clipOn && s.mode == "online" && version.newer(s.latest)
		if trusted && active {
			if frame.Counter > s.clock {
				s.clock = frame.Counter
			}
			if clipOn && version.newer(s.latest) {
				s.latest = version
			}
			e = s.saveClock()
		}
		s.mu.Unlock()
		if !trusted || !active || e != nil {
			s.error(e)
			return
		}
		if !clipOn {
			continue
		}
		s.emit(serviceEvent{Type: "received", ID: session.peer.ID, Name: session.peer.Name, Kind: frame.Kind, Data: frame.Data, Apply: apply})
	}
}

func (s *deviceService) setDevicePaused(id string, paused bool) error {
	s.mu.Lock()
	td, ok := s.trusted[id]
	if !ok {
		s.mu.Unlock()
		return errors.New("device is not paired")
	}
	if td.Paused == paused {
		peer := s.peers[id]
		s.mu.Unlock()
		s.emit(serviceEvent{Type: "device", ID: td.ID, Name: td.Name, Trusted: true, Connected: peer != nil && !paused, Paused: paused, SupportsFiles: peer != nil && peer.supportsFiles})
		return nil
	}
	next := make(map[string]trustedDevice, len(s.trusted))
	for k, v := range s.trusted {
		next[k] = v
	}
	td.Paused = paused
	next[id] = td
	if err := saveTrustedDevices(s.dir, next); err != nil {
		s.mu.Unlock()
		return err
	}
	s.trusted = next
	peer := s.peers[id]
	nearby, hasNearby := s.nearby[id]
	ctx := s.ctx
	active := s.mode != "offline" && ctx != nil
	s.mu.Unlock()

	if paused {
		s.cancelTransfersForPeer(id)
		if peer != nil {
			closeSessionConnection(peer.conn)
		}
		s.emit(serviceEvent{Type: "device", ID: td.ID, Name: td.Name, Trusted: true, Connected: false, Paused: true})
		return nil
	}

	s.emit(serviceEvent{Type: "device", ID: td.ID, Name: td.Name, Trusted: true, Connected: peer != nil, Paused: false, SupportsFiles: peer != nil && peer.supportsFiles})
	if active && peer == nil {
		if hasNearby && time.Now().Before(nearby.Expires) {
			s.connect(ctx, nearby)
		} else {
			s.mu.Lock()
			s.eagerConnect[id] = true
			s.mu.Unlock()
			select {
			case s.rebrowse <- struct{}{}:
			default:
			}
		}
	}
	return nil
}

func (s *deviceService) command(command serviceCommand) error {
	switch command.Type {
	case "mode":
		return s.setMode(command.Mode)
	case "policy":
		cancelFiles := false
		s.mu.Lock()
		if command.Clipboard != nil {
			s.clipboardEnabled = *command.Clipboard
		}
		if command.Files != nil {
			if s.filesEnabled && !*command.Files {
				cancelFiles = true
			}
			s.filesEnabled = *command.Files
		}
		s.mu.Unlock()
		if cancelFiles {
			s.cancelTransfersForPeer("")
		}
		return nil
	case "pause":
		return s.setDevicePaused(command.ID, command.Paused)
	case "local_copy":
		s.mu.Lock()
		if s.clock < 1<<62 {
			s.clock++
			s.latest = itemVersion{Counter: s.clock, Origin: s.id}
			err := s.saveClock()
			s.mu.Unlock()
			return err
		}
		s.mu.Unlock()
		return nil
	case "protect_files":
		cacheDir := s.transferCacheDir()
		nextProtected := make(map[string]bool)
		for _, p := range command.Paths {
			if dirName := readyDirForPath(cacheDir, p); dirName != "" {
				nextProtected[dirName] = true
			}
		}
		s.mu.Lock()
		s.protectedReady = nextProtected
		s.mu.Unlock()
		go func() {
			_ = pruneReadyCache(cacheDir, 0, s.copyProtectedDirs())
		}()
		return nil
	case "send_files":
		return s.startFileTransfers(command.ID, command.Paths, "")
	case "cancel_transfer":
		return s.cancelTransferCommand(command.TransferID)
	case "retry_transfer":
		return s.retryTransferCommand(command.TransferID)
	case "pairing_window":
		s.mu.Lock()
		s.allowPair = command.Approved
		if !s.allowPair {
			for _, answer := range s.pending {
				select {
				case answer <- false:
				default:
				}
			}
		}
		s.mu.Unlock()
		return nil
	case "pair":
		s.mu.Lock()
		device, ok := s.nearby[command.ID]
		ctx := s.ctx
		allowed := s.allowPair && s.mode != "offline"
		s.mu.Unlock()
		if !allowed || !ok || time.Now().After(device.Expires) {
			return errors.New("device unavailable for pairing")
		}
		s.connect(ctx, device)
		return nil
	case "confirm":
		s.mu.Lock()
		answer := s.pending[command.ID]
		s.mu.Unlock()
		if answer == nil {
			return errors.New("pairing request expired")
		}
		select {
		case answer <- command.Approved:
		default:
		}
		return nil
	case "forget":
		s.cancelTransfersForPeer(command.ID)
		s.mu.Lock()
		defer s.mu.Unlock()
		next := make(map[string]trustedDevice, len(s.trusted))
		for id, peer := range s.trusted {
			if id != command.ID {
				next[id] = peer
			}
		}
		if e := saveTrustedDevices(s.dir, next); e != nil {
			return e
		}
		s.trusted = next
		if peer := s.peers[command.ID]; peer != nil {
			closeSessionConnection(peer.conn)
		}
		return nil
	case "send":
		item := message{Kind: command.Kind, Data: command.Data}
		if !validItem(item) {
			return errors.New("unsupported clipboard content or size")
		}
		s.mu.Lock()
		if !s.clipboardEnabled && command.ID == "" {
			s.mu.Unlock()
			return nil
		}
		if !s.clipboardEnabled {
			s.mu.Unlock()
			return errors.New("clipboard sharing is disabled")
		}
		var peers []*pairedSession
		if s.mode != "offline" {
			if command.ID != "" {
				if td, ok := s.trusted[command.ID]; ok && td.Paused {
					s.mu.Unlock()
					return errors.New("device is paused")
				}
				if peer := s.peers[command.ID]; peer != nil {
					peers = append(peers, peer)
				}
			} else if s.mode == "online" {
				for id, peer := range s.peers {
					if !s.trusted[id].Paused {
						peers = append(peers, peer)
					}
				}
			}
		}
		if len(peers) == 0 {
			s.mu.Unlock()
			return errors.New("no connected destination")
		}
		if s.clock >= 1<<62 {
			s.mu.Unlock()
			return errors.New("clipboard clock exhausted")
		}
		s.clock++
		counter := s.clock
		s.latest = itemVersion{Counter: counter, Origin: s.id}
		err := s.saveClock()
		s.mu.Unlock()
		if err != nil {
			return err
		}
		for _, peer := range peers {
			if e := peer.sendVersioned(item, counter); e != nil {
				return e
			}
		}
		return nil
	default:
		return errors.New("unknown device command")
	}
}

func runDeviceService(dir string) error {
	lock, err := acquireState(dir)
	if err != nil {
		return err
	}
	defer lock.Close()
	cacheDir := filepath.Join(dir, "file-transfers")
	cleanupErr := cleanPartialTransfers(cacheDir)
	var output sync.Mutex
	service, e := newDeviceService(dir, deviceName(), func(event serviceEvent) {
		output.Lock()
		defer output.Unlock()
		json.NewEncoder(os.Stdout).Encode(event)
	})
	if e != nil {
		return e
	}
	defer service.setMode("offline")
	service.emit(serviceEvent{Type: "identity", ID: service.id, Name: service.name, Mode: "offline"})
	service.error(cleanupErr)
	for _, peer := range service.trusted {
		service.emit(serviceEvent{Type: "device", ID: peer.ID, Name: peer.Name, Trusted: true, Paused: peer.Paused})
	}
	return runServiceCommands(service, os.Stdin)
}

func runServiceCommands(service *deviceService, source io.Reader) error {
	type queuedSend struct {
		command    serviceCommand
		generation context.Context
	}
	queue := make(chan queuedSend, 2)
	ctx, cancel := context.WithCancel(context.Background())
	var workers sync.WaitGroup
	workers.Add(1)
	go func() {
		defer workers.Done()
		for {
			select {
			case <-ctx.Done():
				return
			case job := <-queue:
				service.mu.Lock()
				active := service.ctx == job.generation && service.mode != "offline"
				service.mu.Unlock()
				if active {
					service.error(service.command(job.command))
				}
			}
		}
	}()
	defer func() { cancel(); service.setMode("offline"); workers.Wait() }()
	input := bufio.NewReader(source)
	for {
		var command serviceCommand
		if e := read(input, maxLine, &command); e != nil {
			if errors.Is(e, io.EOF) {
				return nil
			}
			return e
		}
		if command.Type == "send" {
			service.mu.Lock()
			generation := service.ctx
			service.mu.Unlock()
			select {
			case queue <- queuedSend{command, generation}:
			default:
				service.error(errors.New("transfer busy; try again"))
			}
			continue
		}
		service.error(service.command(command))
	}
}
