package main

import (
	"bytes"
	"crypto/subtle"
	"crypto/tls"
	"crypto/x509"
	"encoding/binary"
	"errors"
	"fmt"
)

// The code is only displayed for an untrusted, user-requested pairing. Both
// screens must confirm the same code before either side persists trust. It is
// bound to this TLS handshake, so a discovery-name/IP substitution cannot make
// two intercepted connections display the same code.
func pairingCode(state tls.ConnectionState) (string, error) {
	if !state.HandshakeComplete || state.Version != tls.VersionTLS13 || len(state.PeerCertificates) == 0 {
		return "", errors.New("pairing requires a completed mutually identified TLS 1.3 connection")
	}
	material, err := state.ExportKeyingMaterial("EXPORTER-BetterClipboard-Pairing-v2", nil, 8)
	if err != nil {
		return "", err
	}
	value := binary.BigEndian.Uint64(material) % 100000000
	return fmt.Sprintf("%04d %04d", value/10000, value%10000), nil
}

func verifyTrustedCertificate(cert *x509.Certificate, expectedID string, devices map[string]trustedDevice) error {
	if cert == nil {
		return errors.New("missing device certificate")
	}
	id := publicKeyID(cert.RawSubjectPublicKeyInfo)
	if subtle.ConstantTimeCompare([]byte(id), []byte(expectedID)) != 1 {
		return errors.New("device key changed")
	}
	device, ok := devices[id]
	if !ok || !bytes.Equal(device.PublicKey, cert.RawSubjectPublicKeyInfo) {
		return errors.New("device is not paired")
	}
	return nil
}
