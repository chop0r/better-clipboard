package main

import (
	"bufio"
	"context"
	"crypto/tls"
	"encoding/json"
	"io"
	"net"
	"sync"
	"testing"
	"time"
)

func TestDeviceStateHasExclusiveLifetimeLock(t *testing.T) {
	dir := t.TempDir()
	first, e := acquireState(dir)
	if e != nil {
		t.Fatal(e)
	}
	second, e := acquireState(dir)
	if e == nil {
		second.Close()
		t.Fatal("concurrent state owner accepted")
	}
	first.Close()
	third, e := acquireState(dir)
	if e != nil {
		t.Fatal("lock did not release", e)
	}
	third.Close()
}
func TestServiceModesGateAutomaticAndManualDelivery(t *testing.T) {
	s, e := newDeviceService(t.TempDir(), "Test Mac", func(serviceEvent) {})
	if e != nil {
		t.Fatal(e)
	}
	left, right := net.Pipe()
	defer left.Close()
	defer right.Close()
	peer := &pairedSession{conn: left, reader: bufio.NewReader(left), peer: trustedDevice{ID: "test", Name: "Windows"}}
	receiver := &pairedSession{conn: right, reader: bufio.NewReader(right)}
	s.peers["test"] = peer
	item := serviceCommand{Type: "send", Kind: "text", Data: []byte("Привет, Windows! Ёжик 🧪")}
	if e = s.command(item); e == nil {
		t.Fatal("offline auto send accepted")
	}
	item.ID = "test"
	if e = s.command(item); e == nil {
		t.Fatal("offline manual send accepted")
	}
	s.mode = "manual"
	item.ID = ""
	if e = s.command(item); e == nil {
		t.Fatal("manual mode auto send accepted")
	}
	transfer := func() {
		t.Helper()
		done := make(chan error, 1)
		go func() { done <- s.command(item) }()
		got, e := receiver.receive()
		if e != nil || string(got.Data) != string(item.Data) {
			t.Fatal("transfer failed", e)
		}
		if e = <-done; e != nil {
			t.Fatal(e)
		}
	}
	item.ID = "test"
	transfer()
	s.mode = "online"
	item.ID = ""
	transfer()
	// Offline closes active connections and discovery while retaining paired keys.
	s.ctx, s.cancel = context.WithCancel(context.Background())
	s.trusted["test"] = peer.peer
	if e = s.setMode("offline"); e != nil {
		t.Fatal(e)
	}
	if len(s.trusted) != 1 || s.mode != "offline" || s.ctx.Err() == nil {
		t.Fatal("offline discarded trust or kept networking")
	}
}

func TestServiceMutualPairDeliveryForgetAndOffline(t *testing.T) {
	leftEvents := make(chan serviceEvent, 32)
	rightEvents := make(chan serviceEvent, 32)
	left, e := newDeviceService(t.TempDir(), "Mac", func(event serviceEvent) { leftEvents <- event })
	if e != nil {
		t.Fatal(e)
	}
	right, e := newDeviceService(t.TempDir(), "Windows", func(event serviceEvent) { rightEvents <- event })
	if e != nil {
		t.Fatal(e)
	}
	for _, s := range []*deviceService{left, right} {
		s.mode = "manual"
		s.allowPair = true
		s.ctx, s.cancel = context.WithCancel(context.Background())
		defer s.cancel()
	}
	a, b := net.Pipe()
	defer a.Close()
	defer b.Close()
	go left.attach(left.ctx, tls.Server(a, sessionTLSConfig(left.cert, true)), false, "")
	go right.attach(right.ctx, tls.Client(b, sessionTLSConfig(right.cert, false)), true, left.id)
	next := func(events <-chan serviceEvent, kind string) serviceEvent {
		t.Helper()
		timer := time.NewTimer(4 * time.Second)
		defer timer.Stop()
		for {
			select {
			case event := <-events:
				if event.Type == "error" {
					t.Fatal(event.Text)
				}
				if event.Type == kind {
					return event
				}
			case <-timer.C:
				t.Fatal("missing service event", kind)
			}
		}
	}
	leftPair := next(leftEvents, "pairing")
	rightPair := next(rightEvents, "pairing")
	if leftPair.Code == "" || leftPair.Code != rightPair.Code {
		t.Fatal("pairing transcript differs")
	}
	if e = left.command(serviceCommand{Type: "confirm", ID: right.id, Approved: true}); e != nil {
		t.Fatal(e)
	}
	if e = right.command(serviceCommand{Type: "confirm", ID: left.id, Approved: true}); e != nil {
		t.Fatal(e)
	}
	next(leftEvents, "connected")
	next(rightEvents, "connected")
	done := make(chan error, 1)
	go func() {
		done <- left.command(serviceCommand{Type: "send", ID: right.id, Kind: "text", Data: []byte("Общий буфер 🧪")})
	}()
	received := next(rightEvents, "received")
	if received.ID != left.id || received.Name != "Mac" || string(received.Data) != "Общий буфер 🧪" {
		t.Fatal("wrong source or payload")
	}
	if e = <-done; e != nil {
		t.Fatal(e)
	}
	if received.Apply {
		t.Fatal("manual reception applied the system clipboard")
	}
	if e = left.setMode("online"); e != nil {
		t.Fatal(e)
	}
	if e = right.setMode("online"); e != nil {
		t.Fatal(e)
	}
	go func() {
		done <- left.command(serviceCommand{Type: "send", Kind: "text", Data: []byte("Онлайн 🧪")})
	}()
	online := next(rightEvents, "received")
	if !online.Apply || string(online.Data) != "Онлайн 🧪" {
		t.Fatal("online update was not applicable")
	}
	if e = <-done; e != nil {
		t.Fatal(e)
	}
	left.mu.Lock()
	connection := left.peers[right.id]
	left.mu.Unlock()
	go func() { done <- connection.sendVersioned(message{Kind: "text", Data: []byte("older copy")}, 1) }()
	older := next(rightEvents, "received")
	if older.Apply {
		t.Fatal("older clipboard version overwrote online content")
	}
	if e = <-done; e != nil {
		t.Fatal(e)
	}
	restarted, err := newDeviceService(left.dir, "Renamed Mac", func(serviceEvent) {})
	if err != nil || restarted.clock < 1 {
		t.Fatal("clipboard version did not survive restart", err)
	}
	if e = left.command(serviceCommand{Type: "forget", ID: right.id}); e != nil {
		t.Fatal(e)
	}
	next(rightEvents, "disconnected")
	stored, e := loadTrustedDevices(left.dir)
	if e != nil || len(stored) != 0 {
		t.Fatal("forget did not persist")
	}
	if e = left.setMode("offline"); e != nil {
		t.Fatal(e)
	}
}

func TestDiscoveryExpiryRetainsTrust(t *testing.T) {
	events := make(chan serviceEvent, 8)
	s, e := newDeviceService(t.TempDir(), "Mac", func(event serviceEvent) { events <- event })
	if e != nil {
		t.Fatal(e)
	}
	s.ctx, s.cancel = context.WithCancel(context.Background())
	defer s.cancel()
	s.mode = "manual"
	s.trusted["paired"] = trustedDevice{ID: "paired", Name: "Windows"}
	s.nearby["paired"] = nearbyDevice{ID: "paired", Name: "Windows", Expires: time.Now().Add(-time.Second)}
	s.reconnect(s.ctx)
	select {
	case event := <-events:
		if event.Type != "device_gone" || !event.Trusted || event.Connected {
			t.Fatal("wrong expiry event")
		}
	default:
		t.Fatal("expired candidate remained visible")
	}
	if len(s.trusted) != 1 || len(s.nearby) != 0 {
		t.Fatal("expiry revoked trust or retained stale IP")
	}
}

func TestDeviceDialFallsBackFromRefusedAddress(t *testing.T) {
	closed, e := net.Listen("tcp4", "127.0.0.1:0")
	if e != nil {
		t.Fatal(e)
	}
	bad := closed.Addr().String()
	closed.Close()
	listener, e := net.Listen("tcp4", "127.0.0.1:0")
	if e != nil {
		t.Fatal(e)
	}
	defer listener.Close()
	conn, e := dialDiscoveredDevice(context.Background(), nearbyDevice{Addresses: []string{bad, listener.Addr().String()}})
	if e != nil {
		t.Fatal("alternate local address was not tried", e)
	}
	defer conn.Close()
	if conn.RemoteAddr().String() != listener.Addr().String() {
		t.Fatal("wrong fallback destination")
	}
}

type blockedWriteConn struct {
	net.Conn
	once    sync.Once
	started chan struct{}
}

func (c *blockedWriteConn) Write(data []byte) (int, error) {
	c.once.Do(func() { close(c.started) })
	return c.Conn.Write(data)
}
func TestOfflineCommandInterruptsBlockedTransfer(t *testing.T) {
	s, e := newDeviceService(t.TempDir(), "Mac", func(serviceEvent) {})
	if e != nil {
		t.Fatal(e)
	}
	s.ctx, s.cancel = context.WithCancel(context.Background())
	defer s.cancel()
	s.mode = "manual"
	left, right := net.Pipe()
	defer left.Close()
	defer right.Close()
	blocked := &blockedWriteConn{Conn: left, started: make(chan struct{})}
	s.peers["peer"] = &pairedSession{conn: blocked, reader: bufio.NewReader(blocked), peer: trustedDevice{ID: "peer"}}
	input, writer := io.Pipe()
	defer input.Close()
	defer writer.Close()
	done := make(chan error, 1)
	go func() { done <- runServiceCommands(s, input) }()
	encoder := json.NewEncoder(writer)
	if e = encoder.Encode(serviceCommand{Type: "send", ID: "peer", Kind: "text", Data: []byte("blocked synthetic transfer")}); e != nil {
		t.Fatal(e)
	}
	select {
	case <-blocked.started:
	case <-time.After(2 * time.Second):
		t.Fatal("transfer did not start")
	}
	if e = encoder.Encode(serviceCommand{Type: "mode", Mode: "offline"}); e != nil {
		t.Fatal(e)
	}
	writer.Close()
	select {
	case e = <-done:
		if e != nil {
			t.Fatal(e)
		}
	case <-time.After(time.Second):
		t.Fatal("Offline waited for network transfer timeout")
	}
}
