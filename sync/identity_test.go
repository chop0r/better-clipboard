package main

import (
	"bytes"
	"os"
	"path/filepath"
	"sync"
	"testing"
)

func TestIdentitySurvivesRestartAndConcurrentCreation(t *testing.T) {
	dir := t.TempDir()
	results := make(chan persistentIdentity, 8)
	var wg sync.WaitGroup
	for i := 0; i < 8; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			identity, err := loadPersistentIdentity(dir)
			if err != nil {
				t.Error(err)
				return
			}
			results <- identity
		}()
	}
	wg.Wait()
	close(results)
	var first []byte
	for identity := range results {
		if first == nil {
			first = identity.Certificate
		}
		if !bytes.Equal(first, identity.Certificate) {
			t.Error("concurrent start rotated identity")
		}
	}
	again, err := loadPersistentIdentity(dir)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(first, again.Certificate) {
		t.Fatal("restart rotated identity")
	}
}

func TestIdentityRejectsCorruptStateAndMismatchedKey(t *testing.T) {
	dir := t.TempDir()
	a, err := loadPersistentIdentity(dir)
	if err != nil {
		t.Fatal(err)
	}
	b, err := newPersistentIdentity()
	if err != nil {
		t.Fatal(err)
	}
	a.PrivateKey = b.PrivateKey
	if _, err = a.certificate(); err == nil {
		t.Fatal("mismatched key accepted")
	}
	if err = os.WriteFile(filepath.Join(dir, "identity.json"), []byte("broken"), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err = loadPersistentIdentity(dir); err == nil {
		t.Fatal("corrupt state silently replaced")
	}
}

func TestTrustCannotUseDeviceNameAsIdentity(t *testing.T) {
	dir := t.TempDir()
	identity, err := loadPersistentIdentity(dir)
	if err != nil {
		t.Fatal(err)
	}
	cert, err := identity.certificate()
	if err != nil {
		t.Fatal(err)
	}
	public := cert.Leaf.RawSubjectPublicKeyInfo
	id := publicKeyID(public)
	devices := map[string]trustedDevice{id: {ID: id, Name: "Laptop", PublicKey: public}}
	if err = saveTrustedDevices(dir, devices); err != nil {
		t.Fatal(err)
	}
	loaded, err := loadTrustedDevices(dir)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(loaded[id].PublicKey, public) {
		t.Fatal("trust did not survive reload")
	}
	devices[id] = trustedDevice{ID: "Laptop", Name: "Laptop", PublicKey: public}
	if err = saveTrustedDevices(dir, devices); err == nil {
		t.Fatal("name substitution accepted")
	}
}
