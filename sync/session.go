package main

import (
	"bufio"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"errors"
	"net"
	"sync"
	"time"
)

// v2 frames are deliberately separate from the legacy invitation protocol.
// A discovered name/address is never sufficient to authorize clipboard access.
type sessionFrame struct {
	Counter  uint64 `json:",omitempty"`
	Version  int    `json:",omitempty"`
	Type     string
	Name     string `json:",omitempty"`
	Approved bool   `json:",omitempty"`
	Kind     string `json:",omitempty"`
	Data     []byte `json:",omitempty"`
}

type pairedSession struct {
	conn    net.Conn
	reader  *bufio.Reader
	peer    trustedDevice
	writeMu sync.Mutex
}

type pairingApproval func(peer trustedDevice, code string) bool

// negotiateSession owns conn on failure. Confirmation is needed on BOTH devices
// for a new pair. Reconnect uses the exact stored public key and no pairing code.
// The handshake timeout is not a lifetime for the trusted device or session.
func negotiateSession(conn *tls.Conn, client bool, expectedID, name string, trusted map[string]trustedDevice, approve pairingApproval, persist func(trustedDevice) error) (_ *pairedSession, err error) {
	success := false
	defer func() {
		if !success {
			closeSessionConnection(conn)
		}
	}()
	if err = conn.SetDeadline(time.Now().Add(90 * time.Second)); err != nil {
		return nil, err
	}
	if err = conn.Handshake(); err != nil {
		return nil, err
	}
	state := conn.ConnectionState()
	if state.Version != tls.VersionTLS13 || len(state.PeerCertificates) != 1 {
		return nil, errors.New("mutual TLS 1.3 identity required")
	}
	cert := state.PeerCertificates[0]
	id := publicKeyID(cert.RawSubjectPublicKeyInfo)
	if expectedID != "" && expectedID != id {
		return nil, errors.New("discovered device key changed")
	}
	peer := trustedDevice{ID: id, PublicKey: append([]byte(nil), cert.RawSubjectPublicKeyInfo...)}
	_, known := trusted[id]
	if known {
		if err = verifyTrustedCertificate(cert, id, trusted); err != nil {
			return nil, err
		}
	}
	mode := "pair"
	if known {
		mode = "resume"
	}
	reader := bufio.NewReader(conn)
	exchange := func(out sessionFrame) (sessionFrame, error) {
		var incoming sessionFrame
		send := func() error { return json.NewEncoder(conn).Encode(out) }
		receive := func() error { return read(reader, 4096, &incoming) }
		if client {
			if e := send(); e != nil {
				return incoming, e
			}
			if e := receive(); e != nil {
				return incoming, e
			}
		} else {
			if e := receive(); e != nil {
				return incoming, e
			}
			if e := send(); e != nil {
				return incoming, e
			}
		}
		return incoming, nil
	}
	hello, err := exchange(sessionFrame{Version: 2, Type: mode, Name: safeDeviceName(name)})
	if err != nil {
		return nil, err
	}
	if hello.Version != 2 || (hello.Type != "pair" && hello.Type != "resume") {
		return nil, errors.New("unsupported device handshake")
	}
	peer.Name = safeDeviceName(hello.Name)
	if peer.Name == "" {
		peer.Name = "Nearby device"
	}
	// Mismatched trust (e.g. forgotten on only one device) must not silently pair
	// again. The UI can explicitly forget/re-pair both devices.
	if hello.Type != mode {
		return nil, errors.New("pairing state differs; forget and pair again")
	}
	if !known {
		code, e := pairingCode(state)
		if e != nil {
			return nil, e
		}
		accepted := approve != nil && approve(peer, code)
		decision, e := exchange(sessionFrame{Version: 2, Type: "confirm", Approved: accepted})
		if e != nil {
			return nil, e
		}
		if !accepted || !decision.Approved || decision.Version != 2 || decision.Type != "confirm" {
			return nil, errors.New("pairing was not confirmed on both devices")
		}
		if persist == nil {
			return nil, errors.New("pairing storage unavailable")
		}
		if e = persist(peer); e != nil {
			return nil, e
		}
		// Each side waits until the other has durably saved trust before any item.
		ready, e := exchange(sessionFrame{Version: 2, Type: "ready"})
		if e != nil {
			return nil, e
		}
		if ready.Version != 2 || ready.Type != "ready" {
			return nil, errors.New("peer did not save pairing")
		}
	} else {
		peer = trusted[id]
	}
	if err = conn.SetDeadline(time.Time{}); err != nil {
		return nil, err
	}
	success = true
	return &pairedSession{conn: conn, reader: reader, peer: peer}, nil
}

// Verification of a known key happens inside negotiation, before any clipboard
// frames are accepted. Unknown keys require explicit confirmation on both ends.
func sessionTLSConfig(cert tls.Certificate, server bool) *tls.Config {
	config := &tls.Config{Certificates: []tls.Certificate{cert}, MinVersion: tls.VersionTLS13, MaxVersion: tls.VersionTLS13}
	if server {
		config.ClientAuth = tls.RequireAnyClientCert
	} else {
		config.InsecureSkipVerify = true // Identity is authenticated by stored SPKI or the confirmed TLS-bound code.
		config.VerifyConnection = func(state tls.ConnectionState) error {
			if len(state.PeerCertificates) != 1 {
				return errors.New("missing device identity")
			}
			_, err := x509.ParsePKIXPublicKey(state.PeerCertificates[0].RawSubjectPublicKeyInfo)
			return err
		}
	}
	return config
}

func (s *pairedSession) send(item message) error {
	return s.sendVersioned(item, 1)
}

func (s *pairedSession) sendVersioned(item message, counter uint64) error {
	if !validItem(item) {
		return errors.New("unsupported clipboard content or size")
	}
	s.writeMu.Lock()
	defer s.writeMu.Unlock()
	if err := s.conn.SetWriteDeadline(time.Now().Add(15 * time.Second)); err != nil {
		return err
	}
	err := json.NewEncoder(s.conn).Encode(sessionFrame{Version: 2, Type: "item", Kind: item.Kind, Data: item.Data, Counter: counter})
	if err != nil {
		closeSessionConnection(s.conn)
		return err
	}
	return s.conn.SetWriteDeadline(time.Time{})
}
func (s *pairedSession) receive() (message, error) {
	frame, err := s.receiveFrame()
	if err != nil {
		return message{}, err
	}
	return message{Type: "received", Kind: frame.Kind, Data: frame.Data, Name: s.peer.Name}, nil
}

func (s *pairedSession) receiveFrame() (sessionFrame, error) {
	var frame sessionFrame
	if err := read(s.reader, maxLine, &frame); err != nil {
		return frame, err
	}
	item := message{Type: "received", Kind: frame.Kind, Data: frame.Data, Name: s.peer.Name}
	if frame.Version != 2 || frame.Type != "item" || frame.Counter == 0 || frame.Counter > 1<<62 || !validItem(item) {
		return frame, errors.New("invalid clipboard frame")
	}
	return frame, nil
}

// Cancellation must not wait for the other device to read a TLS close-notify.
func closeSessionConnection(conn net.Conn) {
	if secured, ok := conn.(*tls.Conn); ok {
		secured.NetConn().Close()
		return
	}
	conn.Close()
}
