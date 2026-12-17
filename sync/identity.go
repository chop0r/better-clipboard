package main

import (
	"bytes"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math/big"
	"os"
	"path/filepath"
	"time"
)

// Identity is independent of host names and IP addresses. Its private key never
// enters discovery messages, clipboard items, stdout or release artifacts.
type persistentIdentity struct {
	Certificate []byte
	PrivateKey  []byte
}

type trustedDevice struct {
	ID        string
	Name      string
	PublicKey []byte
	Paused    bool `json:",omitempty"`
}

func publicKeyID(key []byte) string {
	hash := sha256.Sum256(key)
	return hex.EncodeToString(hash[:])
}

func (identity persistentIdentity) certificate() (tls.Certificate, error) {
	cert, err := x509.ParseCertificate(identity.Certificate)
	if err != nil {
		return tls.Certificate{}, errors.New("invalid device certificate")
	}
	parsed, err := x509.ParsePKCS8PrivateKey(identity.PrivateKey)
	if err != nil {
		return tls.Certificate{}, errors.New("invalid device private key")
	}
	key, ok := parsed.(*ecdsa.PrivateKey)
	if !ok {
		return tls.Certificate{}, errors.New("unsupported device private key")
	}
	public, err := x509.MarshalPKIXPublicKey(&key.PublicKey)
	if err != nil || !bytes.Equal(public, cert.RawSubjectPublicKeyInfo) {
		return tls.Certificate{}, errors.New("device certificate and key do not match")
	}
	return tls.Certificate{Certificate: [][]byte{identity.Certificate}, PrivateKey: key, Leaf: cert}, nil
}

func newPersistentIdentity() (persistentIdentity, error) {
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return persistentIdentity{}, err
	}
	serial, err := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 128))
	if err != nil {
		return persistentIdentity{}, err
	}
	now := time.Now()
	template := x509.Certificate{SerialNumber: serial, NotBefore: now.Add(-time.Hour), NotAfter: now.AddDate(10, 0, 0), KeyUsage: x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageClientAuth, x509.ExtKeyUsageServerAuth}}
	cert, err := x509.CreateCertificate(rand.Reader, &template, &template, &key.PublicKey, key)
	if err != nil {
		return persistentIdentity{}, err
	}
	private, err := x509.MarshalPKCS8PrivateKey(key)
	return persistentIdentity{Certificate: cert, PrivateKey: private}, err
}

func readPrivateJSON(path string, target any) error {
	info, err := os.Lstat(path)
	if err != nil {
		return err
	}
	if !info.Mode().IsRegular() {
		return errors.New("device state must be a regular file")
	}
	file, err := os.Open(path)
	if err != nil {
		return err
	}
	defer file.Close()
	decoder := json.NewDecoder(io.LimitReader(file, 1024*1024))
	if err := decoder.Decode(target); err != nil {
		return errors.New("invalid device state")
	}
	return nil
}

func writePrivateTemp(dir string, value any) (string, error) {
	data, err := json.Marshal(value)
	if err != nil {
		return "", err
	}
	file, err := os.CreateTemp(dir, ".device-*")
	if err != nil {
		return "", err
	}
	name := file.Name()
	success := false
	defer func() {
		file.Close()
		if !success {
			os.Remove(name)
		}
	}()
	if err = file.Chmod(0600); err != nil {
		return "", err
	}
	if _, err = file.Write(data); err != nil {
		return "", err
	}
	if err = file.Sync(); err != nil {
		return "", err
	}
	if err = file.Close(); err != nil {
		return "", err
	}
	success = true
	return name, nil
}

func loadPersistentIdentity(dir string) (persistentIdentity, error) {
	if err := os.MkdirAll(dir, 0700); err != nil {
		return persistentIdentity{}, err
	}
	path := filepath.Join(dir, "identity.json")
	var identity persistentIdentity
	err := readPrivateJSON(path, &identity)
	if err == nil {
		_, err = identity.certificate()
		return identity, err
	}
	if !os.IsNotExist(err) {
		return persistentIdentity{}, err
	}
	identity, err = newPersistentIdentity()
	if err != nil {
		return persistentIdentity{}, err
	}
	temporary, err := writePrivateTemp(dir, identity)
	if err != nil {
		return persistentIdentity{}, err
	}
	defer os.Remove(temporary)
	// A hard link publishes a fully written file without replacing an identity
	// concurrently created by another process. Never silently rotate device keys.
	if err = os.Link(temporary, path); err != nil {
		if !os.IsExist(err) {
			return persistentIdentity{}, err
		}
		if err = readPrivateJSON(path, &identity); err != nil {
			return persistentIdentity{}, err
		}
	}
	_, err = identity.certificate()
	return identity, err
}

// Only call after both devices have explicitly approved the pairing transcript.
func loadTrustedDevices(dir string) (map[string]trustedDevice, error) {
	devices := make(map[string]trustedDevice)
	err := readPrivateJSON(filepath.Join(dir, "trusted.json"), &devices)
	if os.IsNotExist(err) {
		return devices, nil
	}
	if err != nil {
		return nil, err
	}
	for id, device := range devices {
		if id != device.ID || id != publicKeyID(device.PublicKey) {
			return nil, errors.New("invalid trusted device identity")
		}
		if _, err := x509.ParsePKIXPublicKey(device.PublicKey); err != nil {
			return nil, errors.New("invalid trusted device public key")
		}
	}
	return devices, nil
}

func saveTrustedDevices(dir string, devices map[string]trustedDevice) error {
	for id, device := range devices {
		if id != device.ID || id != publicKeyID(device.PublicKey) {
			return fmt.Errorf("invalid trusted device identity")
		}
		if _, err := x509.ParsePKIXPublicKey(device.PublicKey); err != nil {
			return errors.New("invalid trusted device public key")
		}
	}
	temporary, err := writePrivateTemp(dir, devices)
	if err != nil {
		return err
	}
	defer os.Remove(temporary)
	path := filepath.Join(dir, "trusted.json")
	if info, err := os.Lstat(path); err == nil && !info.Mode().IsRegular() {
		return errors.New("trusted state must be a regular file")
	}
	return os.Rename(temporary, path)
}
