package main

import (
	"bytes"
	"crypto/tls"
	"image"
	"image/png"
	"net"
	"testing"
	"time"
)

type sessionResult struct {
	session *pairedSession
	err     error
}

func TestPersistentSessionPairResumeAndTransfer(t *testing.T) {
	a, _ := newPersistentIdentity()
	b, _ := newPersistentIdentity()
	ca, _ := a.certificate()
	cb, _ := b.certificate()
	aid := publicKeyID(ca.Leaf.RawSubjectPublicKeyInfo)
	bid := publicKeyID(cb.Leaf.RawSubjectPublicKeyInfo)
	leftTrust := map[string]trustedDevice{}
	rightTrust := map[string]trustedDevice{}
	var leftCode, rightCode string
	connect := func(resume bool) (*pairedSession, *pairedSession) {
		t.Helper()
		left, right := net.Pipe()
		done := make(chan sessionResult, 1)
		go func() {
			s, e := negotiateSession(tls.Server(left, sessionTLSConfig(ca, true)), false, "", "Mac", leftTrust, func(_ trustedDevice, code string) bool { leftCode = code; return !resume }, func(peer trustedDevice) error { leftTrust[peer.ID] = peer; return nil })
			done <- sessionResult{s, e}
		}()
		client, e := negotiateSession(tls.Client(right, sessionTLSConfig(cb, false)), true, aid, "Windows", rightTrust, func(_ trustedDevice, code string) bool { rightCode = code; return !resume }, func(peer trustedDevice) error { rightTrust[peer.ID] = peer; return nil })
		server := <-done
		if e != nil || server.err != nil {
			t.Fatalf("session failed: client=%v server=%v", e, server.err)
		}
		return server.session, client
	}
	server, client := connect(false)
	if leftCode == "" || leftCode != rightCode || len(leftTrust) != 1 || len(rightTrust) != 1 {
		t.Fatal("mutual pairing did not persist")
	}
	if server.peer.ID != bid || client.peer.ID != aid {
		t.Fatal("wrong authenticated peer")
	}
	transfer := func(sender, receiver *pairedSession) {
		t.Helper()
		done := make(chan error, 1)
		go func() { done <- sender.send(message{Kind: "text", Data: []byte("Привет, Ёжик! 🧪")}) }()
		item, e := receiver.receive()
		if e != nil || string(item.Data) != "Привет, Ёжик! 🧪" {
			t.Fatal("Unicode transfer failed")
		}
		if e = <-done; e != nil {
			t.Fatal(e)
		}
	}
	transfer(server, client)
	transfer(client, server)
	var pngBytes bytes.Buffer
	if err := png.Encode(&pngBytes, image.NewRGBA(image.Rect(0, 0, 80, 48))); err != nil {
		t.Fatal(err)
	}
	for _, direction := range [][2]*pairedSession{{server, client}, {client, server}} {
		done := make(chan error, 1)
		go func() { done <- direction[0].send(message{Kind: "png", Data: pngBytes.Bytes()}) }()
		item, err := direction[1].receive()
		if err != nil || item.Kind != "png" || !bytes.Equal(item.Data, pngBytes.Bytes()) {
			t.Fatal("PNG transfer changed bytes", err)
		}
		if err = <-done; err != nil {
			t.Fatal(err)
		}
	}
	// Close the underlying test pipe directly to avoid TLS close-notify blocking.
	server.conn.(*tls.Conn).NetConn().Close()
	client.conn.(*tls.Conn).NetConn().Close()
	leftCode = ""
	rightCode = ""
	server, client = connect(true)
	defer server.conn.(*tls.Conn).NetConn().Close()
	defer client.conn.(*tls.Conn).NetConn().Close()
	if leftCode != "" || rightCode != "" {
		t.Fatal("trusted reconnect requested a code")
	}
	transfer(server, client)
}

func TestSessionRejectionNeverPersistsTrust(t *testing.T) {
	a, _ := newPersistentIdentity()
	b, _ := newPersistentIdentity()
	ca, _ := a.certificate()
	cb, _ := b.certificate()
	left, right := net.Pipe()
	defer left.Close()
	defer right.Close()
	saved := make(chan bool, 2)
	done := make(chan error, 1)
	persist := func(trustedDevice) error { saved <- true; return nil }
	go func() {
		_, e := negotiateSession(tls.Server(left, sessionTLSConfig(ca, true)), false, "", "Mac", nil, func(trustedDevice, string) bool { return false }, persist)
		done <- e
	}()
	_, e := negotiateSession(tls.Client(right, sessionTLSConfig(cb, false)), true, "", "Windows", nil, func(trustedDevice, string) bool { return true }, persist)
	if e == nil {
		t.Fatal("one-sided confirmation accepted")
	}
	select {
	case e = <-done:
		if e == nil {
			t.Fatal("server accepted rejected pairing")
		}
	case <-time.After(7 * time.Second):
		t.Fatal("rejection did not close")
	}
	if len(saved) != 0 {
		t.Fatal("rejected device saved")
	}
}
