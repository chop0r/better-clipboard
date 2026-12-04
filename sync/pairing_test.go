package main

import (
	"crypto/tls"
	"net"
	"testing"
)

func TestPairingCodeAgreesAcrossMutualTLS(t *testing.T) {
	first, err := newPersistentIdentity()
	if err != nil {
		t.Fatal(err)
	}
	second, err := newPersistentIdentity()
	if err != nil {
		t.Fatal(err)
	}
	a, err := first.certificate()
	if err != nil {
		t.Fatal(err)
	}
	b, err := second.certificate()
	if err != nil {
		t.Fatal(err)
	}
	left, right := net.Pipe()
	defer left.Close()
	defer right.Close()
	server := tls.Server(left, &tls.Config{MinVersion: tls.VersionTLS13, Certificates: []tls.Certificate{a}, ClientAuth: tls.RequireAnyClientCert})
	client := tls.Client(right, &tls.Config{MinVersion: tls.VersionTLS13, Certificates: []tls.Certificate{b}, InsecureSkipVerify: true}) // Only this untrusted pairing test; approval is by channel-bound code.
	done := make(chan error, 1)
	go func() { done <- server.Handshake() }()
	if err = client.Handshake(); err != nil {
		t.Fatal(err)
	}
	if err = <-done; err != nil {
		t.Fatal(err)
	}
	x, err := pairingCode(server.ConnectionState())
	if err != nil {
		t.Fatal(err)
	}
	y, err := pairingCode(client.ConnectionState())
	if err != nil {
		t.Fatal(err)
	}
	if x != y || len(x) != 9 {
		t.Fatal("pairing codes do not match")
	}
	// Do not print codes or key material in test output.
}

func TestResumeTrustUsesKeyNotNameOrAddress(t *testing.T) {
	first, err := newPersistentIdentity()
	if err != nil {
		t.Fatal(err)
	}
	second, err := newPersistentIdentity()
	if err != nil {
		t.Fatal(err)
	}
	a, err := first.certificate()
	if err != nil {
		t.Fatal(err)
	}
	b, err := second.certificate()
	if err != nil {
		t.Fatal(err)
	}
	id := publicKeyID(a.Leaf.RawSubjectPublicKeyInfo)
	peers := map[string]trustedDevice{id: {ID: id, Name: "Same laptop", PublicKey: a.Leaf.RawSubjectPublicKeyInfo}}
	if err = verifyTrustedCertificate(a.Leaf, id, peers); err != nil {
		t.Fatal(err)
	}
	if err = verifyTrustedCertificate(b.Leaf, id, peers); err == nil {
		t.Fatal("different key accepted")
	}
	delete(peers, id)
	if err = verifyTrustedCertificate(a.Leaf, id, peers); err == nil {
		t.Fatal("revoked device accepted")
	}
}
