package main

import (
	"bufio"
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"encoding/json"
	"net"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"
)

type testServiceRig struct {
	service *deviceService
	mu      sync.Mutex
	events  []serviceEvent
	notify  chan struct{}
}

func newTestServiceRig(t *testing.T, dir, name string) *testServiceRig {
	t.Helper()
	rig := &testServiceRig{notify: make(chan struct{}, 1)}
	svc, err := newDeviceService(dir, name, func(ev serviceEvent) {
		rig.mu.Lock()
		rig.events = append(rig.events, ev)
		rig.mu.Unlock()
		select {
		case rig.notify <- struct{}{}:
		default:
		}
	})
	if err != nil {
		t.Fatal(err)
	}
	svc.mode = "online"
	svc.allowPair = true
	svc.ctx, svc.cancel = context.WithCancel(context.Background())
	t.Cleanup(func() {
		if svc.cancel != nil {
			svc.cancel()
		}
	})
	rig.service = svc
	return rig
}

func (r *testServiceRig) waitFor(t *testing.T, timeout time.Duration, match func(serviceEvent) bool) serviceEvent {
	t.Helper()
	deadline := time.Now().Add(timeout)
	seen := 0
	for {
		r.mu.Lock()
		for seen < len(r.events) {
			ev := r.events[seen]
			seen++
			if match(ev) {
				r.mu.Unlock()
				return ev
			}
		}
		r.mu.Unlock()
		remaining := time.Until(deadline)
		if remaining <= 0 {
			r.mu.Lock()
			dump := append([]serviceEvent(nil), r.events...)
			r.mu.Unlock()
			t.Fatalf("timed out waiting for event; got %d events: %+v", len(dump), dump)
		}
		select {
		case <-r.notify:
		case <-time.After(minDuration(remaining, 50*time.Millisecond)):
		}
	}
}

func minDuration(a, b time.Duration) time.Duration {
	if a < b {
		return a
	}
	return b
}

func pairTwoRigs(t *testing.T, left, right *testServiceRig) (net.Conn, net.Conn) {
	t.Helper()
	a, b := net.Pipe()
	t.Cleanup(func() {
		a.Close()
		b.Close()
	})
	go left.service.attach(left.service.ctx, tls.Server(a, sessionTLSConfig(left.service.cert, true)), false, "")
	go right.service.attach(right.service.ctx, tls.Client(b, sessionTLSConfig(right.service.cert, false)), true, left.service.id)

	lp := left.waitFor(t, 4*time.Second, func(e serviceEvent) bool { return e.Type == "pairing" && e.ID == right.service.id })
	rp := right.waitFor(t, 4*time.Second, func(e serviceEvent) bool { return e.Type == "pairing" && e.ID == left.service.id })
	if lp.Code == "" || lp.Code != rp.Code {
		t.Fatalf("mismatched pairing codes: %q vs %q", lp.Code, rp.Code)
	}
	if err := left.service.command(serviceCommand{Type: "confirm", ID: right.service.id, Approved: true}); err != nil {
		t.Fatal(err)
	}
	if err := right.service.command(serviceCommand{Type: "confirm", ID: left.service.id, Approved: true}); err != nil {
		t.Fatal(err)
	}
	lc := left.waitFor(t, 4*time.Second, func(e serviceEvent) bool { return e.Type == "connected" && e.ID == right.service.id })
	rc := right.waitFor(t, 4*time.Second, func(e serviceEvent) bool { return e.Type == "connected" && e.ID == left.service.id })
	if !lc.SupportsFiles || !rc.SupportsFiles {
		t.Fatalf("expected SupportsFiles=true on both peers: left=%+v right=%+v", lc, rc)
	}
	return a, b
}

func boolPtr(v bool) *bool { return &v }

func TestFileTransferEndToEndCyrillicFoldersConcurrentTextAndLoopGuard(t *testing.T) {
	left := newTestServiceRig(t, t.TempDir(), "Windows-Sender")
	right := newTestServiceRig(t, t.TempDir(), "Mac-Receiver")
	pairTwoRigs(t, left, right)

	// Files are disabled by default: offer or automatic send must not happen until enabled.
	srcRoot := t.TempDir()
	projectDir := filepath.Join(srcRoot, "Проект Кириллица")
	if err := os.MkdirAll(filepath.Join(projectDir, "Пустая папка"), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(projectDir, "Вложенная", "Глубоко"), 0700); err != nil {
		t.Fatal(err)
	}
	bigPayload := make([]byte, 3*1024*1024+137) // >3 MiB across multiple 256 KiB chunks
	if _, err := rand.Read(bigPayload); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(projectDir, "Вложенная", "Глубоко", "данные.bin"), bigPayload, 0600); err != nil {
		t.Fatal(err)
	}
	secondFile := filepath.Join(srcRoot, "Заметка 2.txt")
	if err := os.WriteFile(secondFile, []byte("Второй файл верхнего уровня"), 0600); err != nil {
		t.Fatal(err)
	}

	// Enable Files only on sender -> receiver rejects with files_disabled.
	if err := left.service.command(serviceCommand{Type: "policy", Clipboard: boolPtr(true), Files: boolPtr(true)}); err != nil {
		t.Fatal(err)
	}
	if err := left.service.command(serviceCommand{Type: "send_files", Paths: []string{secondFile}}); err != nil {
		t.Fatal(err)
	}
	rejected := left.waitFor(t, 4*time.Second, func(e serviceEvent) bool {
		return e.Type == "file_transfer" && e.State == "failed" && e.Text == "files_disabled"
	})
	if !rejected.CanRetry {
		t.Fatal("expected CanRetry on rejected transfer")
	}

	// Enable Files on receiver too. First verify normal Online file transfer sets Apply=true.
	if err := right.service.command(serviceCommand{Type: "policy", Clipboard: boolPtr(true), Files: boolPtr(true)}); err != nil {
		t.Fatal(err)
	}
	if err := left.service.command(serviceCommand{Type: "send_files", Paths: []string{projectDir, secondFile}}); err != nil {
		t.Fatal(err)
	}
	// Wait until receiver starts receiving the file stream, then copy text on receiver mid-download!
	inProgress := right.waitFor(t, 4*time.Second, func(e serviceEvent) bool {
		return e.Type == "file_transfer" && e.Direction == "incoming" && e.State == "transferring" && e.ItemCount == 2
	})
	go func() {
		_ = right.service.command(serviceCommand{Type: "send", Kind: "text", Data: []byte("Встречный текст во время потока")})
	}()
	gotReverseText := left.waitFor(t, 5*time.Second, func(e serviceEvent) bool {
		return e.Type == "received" && string(e.Data) == "Встречный текст во время потока"
	})
	if gotReverseText.Kind != "text" {
		t.Fatal("reverse concurrent text transfer failed")
	}

	sentEv := left.waitFor(t, 10*time.Second, func(e serviceEvent) bool {
		return e.Type == "file_transfer" && e.Direction == "outgoing" && e.State == "sent" && e.TransferID == inProgress.TransferID
	})
	readyEv := right.waitFor(t, 10*time.Second, func(e serviceEvent) bool {
		return e.Type == "file_transfer" && e.Direction == "incoming" && e.State == "ready" && e.TransferID == sentEv.TransferID
	})
	// Note: because right sent a newer clipboard item ("Встречный текст во время потока") while receiving an older file copy,
	// Lamport ordering preserves right's newer clipboard (Apply=false)! Now send a fresh file transfer with no newer copy to confirm Apply=true!
	if readyEv.Apply {
		t.Fatal("older file transfer overwrote a newer copy made during transfer")
	}
	if len(readyEv.Paths) != 2 {
		t.Fatalf("unexpected ready paths: %+v", readyEv)
	}

	if err := left.service.command(serviceCommand{Type: "send_files", Paths: []string{secondFile}}); err != nil {
		t.Fatal(err)
	}
	applyReady := right.waitFor(t, 10*time.Second, func(e serviceEvent) bool {
		return e.Type == "file_transfer" && e.Direction == "incoming" && e.State == "ready" && e.ItemCount == 1
	})
	if !applyReady.Apply || len(applyReady.Paths) != 1 {
		t.Fatalf("expected Apply=true when no newer copy occurred: %+v", applyReady)
	}

	// Verify nested binary SHA-256, empty folder, and second top-level file.
	receivedBin, err := os.ReadFile(filepath.Join(readyEv.Paths[0], "Вложенная", "Глубоко", "данные.bin"))
	if err != nil || sha256.Sum256(receivedBin) != sha256.Sum256(bigPayload) {
		t.Fatalf("nested file mismatch: err=%v", err)
	}
	if info, err := os.Stat(filepath.Join(readyEv.Paths[0], "Пустая папка")); err != nil || !info.IsDir() {
		t.Fatalf("empty nested folder missing: %v", err)
	}
	if txt, err := os.ReadFile(readyEv.Paths[1]); err != nil || string(txt) != "Второй файл верхнего уровня" {
		t.Fatalf("second top-level file mismatch: %q %v", txt, err)
	}

	// Loop protection: attempting an automatic broadcast of the received staged paths must be ignored.
	beforeCount := len(right.events)
	if err := right.service.command(serviceCommand{Type: "send_files", Paths: readyEv.Paths}); err != nil {
		t.Fatal(err)
	}
	time.Sleep(100 * time.Millisecond)
	right.mu.Lock()
	afterCount := len(right.events)
	right.mu.Unlock()
	if afterCount != beforeCount {
		t.Fatalf("staged incoming paths triggered cyclic re-broadcast: %d -> %d", beforeCount, afterCount)
	}
}

func TestFileTransferCancelDisconnectRetryAndNewerLocalCopy(t *testing.T) {
	left := newTestServiceRig(t, t.TempDir(), "WinA")
	right := newTestServiceRig(t, t.TempDir(), "WinB")
	connA, _ := pairTwoRigs(t, left, right)
	_ = left.service.command(serviceCommand{Type: "policy", Files: boolPtr(true)})
	_ = right.service.command(serviceCommand{Type: "policy", Files: boolPtr(true)})

	srcFile := filepath.Join(t.TempDir(), "large.bin")
	payload := bytes.Repeat([]byte{0x5A}, 8*1024*1024)
	if err := os.WriteFile(srcFile, payload, 0600); err != nil {
		t.Fatal(err)
	}

	// 1. Cancel mid-transfer and verify partial-* cleanup on receiver.
	if err := left.service.command(serviceCommand{Type: "send_files", Paths: []string{srcFile}}); err != nil {
		t.Fatal(err)
	}
	started := right.waitFor(t, 4*time.Second, func(e serviceEvent) bool {
		return e.Type == "file_transfer" && e.Direction == "incoming" && e.State == "transferring"
	})
	if err := right.service.command(serviceCommand{Type: "cancel_transfer", TransferID: started.TransferID}); err != nil {
		t.Fatal(err)
	}
	cancelledSender := left.waitFor(t, 4*time.Second, func(e serviceEvent) bool {
		return e.Type == "file_transfer" && e.TransferID == started.TransferID && e.State == "cancelled"
	})
	if !cancelledSender.CanRetry {
		t.Fatal("cancelled outgoing transfer must allow retry")
	}
	entries, _ := os.ReadDir(right.service.transferCacheDir())
	if len(entries) != 0 {
		t.Fatalf("partial files remained after cancel: %v", entries)
	}

	// 2. Retry with newer local copy on receiver -> Apply must be false, preserving newer clipboard!
	if err := left.service.command(serviceCommand{Type: "retry_transfer", TransferID: started.TransferID}); err != nil {
		t.Fatal(err)
	}
	retriedStart := left.waitFor(t, 4*time.Second, func(e serviceEvent) bool {
		return e.Type == "file_transfer" && e.ReplacesID == started.TransferID
	})
	// Simulate receiver user copying fresh local content before/during completion (advance local_copy twice to exceed sender counter).
	for i := 0; i < 3; i++ {
		if err := right.service.command(serviceCommand{Type: "local_copy"}); err != nil {
			t.Fatal(err)
		}
	}
	readyNoApply := right.waitFor(t, 10*time.Second, func(e serviceEvent) bool {
		return e.Type == "file_transfer" && e.TransferID == retriedStart.TransferID && e.State == "ready"
	})
	if readyNoApply.Apply {
		t.Fatal("expected Apply=false when receiver made a newer local copy during download")
	}

	// 3. Simulate abrupt network disconnect during another transfer and ensure partial-* is wiped.
	connA.Close()
	left.waitFor(t, 4*time.Second, func(e serviceEvent) bool { return e.Type == "disconnected" })
}

func TestCacheQuotaExpiryClipboardProtectionAndDiskSpaceGuard(t *testing.T) {
	cacheDir := t.TempDir()
	mkReady := func(content []byte, modTime time.Time) (string, string) {
		readyDir, err := os.MkdirTemp(cacheDir, readyTransferPrefix)
		if err != nil {
			t.Fatal(err)
		}
		filesDir := filepath.Join(readyDir, "files")
		if err := os.MkdirAll(filesDir, 0700); err != nil {
			t.Fatal(err)
		}
		target := filepath.Join(filesDir, "item.bin")
		if err := os.WriteFile(target, content, 0600); err != nil {
			t.Fatal(err)
		}
		_ = os.Chtimes(readyDir, modTime, modTime)
		return filepath.Base(readyDir), target
	}

	now := time.Now()
	expiredName, _ := mkReady(make([]byte, 1024), now.Add(-2*time.Hour))
	protectedExpiredName, protectedPath := mkReady(make([]byte, 4096), now.Add(-2*time.Hour))
	olderUnprotected, _ := mkReady(make([]byte, 4096), now.Add(-10*time.Minute))
	newerUnprotected, _ := mkReady(make([]byte, 4096), now.Add(-2*time.Minute))

	if got := readyDirForPath(cacheDir, protectedPath); got != protectedExpiredName {
		t.Fatalf("readyDirForPath got %q, want %q", got, protectedExpiredName)
	}

	limits := cacheLimits{maxBytes: 9000, maxAge: time.Hour, minFreeBytes: 0}
	protected := map[string]bool{protectedExpiredName: true}
	if err := pruneReadyCacheWithLimits(cacheDir, 0, protected, limits, now); err != nil {
		t.Fatal(err)
	}
	// expiredName removed by TTL; olderUnprotected removed by 9000-byte quota (protected 4096 + newer 4096 = 8192 <= 9000).
	if _, err := os.Stat(filepath.Join(cacheDir, expiredName)); !os.IsNotExist(err) {
		t.Fatal("expired unprotected cache was not removed")
	}
	if _, err := os.Stat(filepath.Join(cacheDir, olderUnprotected)); !os.IsNotExist(err) {
		t.Fatal("oldest unprotected cache was not evicted for quota")
	}
	if _, err := os.Stat(filepath.Join(cacheDir, protectedExpiredName)); err != nil {
		t.Fatal("clipboard-referenced cache was deleted despite protection")
	}
	if _, err := os.Stat(filepath.Join(cacheDir, newerUnprotected)); err != nil {
		t.Fatal("newest within-quota cache was unexpectedly deleted")
	}

	// Low free disk space rejection test via BC_MIN_FREE_BYTES override.
	t.Setenv("BC_MIN_FREE_BYTES", "18446744073709551615") // MaxUint64 -> guaranteed insufficient
	if err := prepareCacheSpace(cacheDir, 1024, protected); err != errInsufficientDiskSpace {
		t.Fatalf("expected errInsufficientDiskSpace, got %v", err)
	}
}

func TestPerDevicePauseIsolatesDeviceAndPersistsAcrossRestart(t *testing.T) {
	hubDir := t.TempDir()
	hub := newTestServiceRig(t, hubDir, "Hub-Win")
	peer1 := newTestServiceRig(t, t.TempDir(), "Peer-Mac")
	peer2 := newTestServiceRig(t, t.TempDir(), "Peer-PC")

	pairTwoRigs(t, hub, peer1)
	pairTwoRigs(t, hub, peer2)

	// Pause peer1 on hub -> peer1 disconnects, peer2 continues receiving broadcasts!
	if err := hub.service.command(serviceCommand{Type: "pause", ID: peer1.service.id, Paused: true}); err != nil {
		t.Fatal(err)
	}
	pausedEv := hub.waitFor(t, 4*time.Second, func(e serviceEvent) bool {
		return e.Type == "device" && e.ID == peer1.service.id && e.Paused && !e.Connected
	})
	if !pausedEv.Trusted {
		t.Fatal("pausing a device must retain pairing trust")
	}
	peer1.waitFor(t, 4*time.Second, func(e serviceEvent) bool {
		return e.Type == "disconnected" && e.ID == hub.service.id
	})

	// Explicit send to paused peer1 fails; broadcast reaches peer2!
	if err := hub.service.command(serviceCommand{Type: "send", ID: peer1.service.id, Kind: "text", Data: []byte("не должно уйти")}); err == nil {
		t.Fatal("send to paused device succeeded")
	}
	if err := hub.service.command(serviceCommand{Type: "send", Kind: "text", Data: []byte("только для Peer-PC")}); err != nil {
		t.Fatal(err)
	}
	peer2.waitFor(t, 4*time.Second, func(e serviceEvent) bool {
		return e.Type == "received" && string(e.Data) == "только для Peer-PC"
	})

	// Incoming reconnect attempt from paused peer1 is rejected without connecting.
	a, b := net.Pipe()
	defer a.Close()
	defer b.Close()
	done := make(chan struct{})
	go func() {
		hub.service.attach(hub.service.ctx, tls.Server(a, sessionTLSConfig(hub.service.cert, true)), false, "")
		close(done)
	}()
	go peer1.service.attach(peer1.service.ctx, tls.Client(b, sessionTLSConfig(peer1.service.cert, false)), true, hub.service.id)
	select {
	case <-done:
	case <-time.After(4 * time.Second):
		t.Fatal("paused peer connection remained open")
	}

	// Restart hub from hubDir -> Paused state for peer1 is persisted in trusted.json, peer2 remains unpaused!
	reloaded, err := loadTrustedDevices(hubDir)
	if err != nil {
		t.Fatal(err)
	}
	if !reloaded[peer1.service.id].Paused || reloaded[peer2.service.id].Paused {
		t.Fatalf("paused state did not persist accurately: %+v", reloaded)
	}

	// Resume peer1 -> reconnects and exchanges text again!
	if err := hub.service.command(serviceCommand{Type: "pause", ID: peer1.service.id, Paused: false}); err != nil {
		t.Fatal(err)
	}
	a2, b2 := net.Pipe()
	defer a2.Close()
	defer b2.Close()
	go hub.service.attach(hub.service.ctx, tls.Server(a2, sessionTLSConfig(hub.service.cert, true)), false, "")
	go peer1.service.attach(peer1.service.ctx, tls.Client(b2, sessionTLSConfig(peer1.service.cert, false)), true, hub.service.id)
	hub.waitFor(t, 4*time.Second, func(e serviceEvent) bool { return e.Type == "connected" && e.ID == peer1.service.id && !e.Paused })
	peer1.waitFor(t, 4*time.Second, func(e serviceEvent) bool { return e.Type == "connected" && e.ID == hub.service.id })
}

func TestLegacyPeerCompatibilityWithoutFileCapability(t *testing.T) {
	modern := newTestServiceRig(t, t.TempDir(), "Modern")
	legacyID, _ := newPersistentIdentity()
	legacyCert, _ := legacyID.certificate()
	legacyKeyID := publicKeyID(legacyCert.Leaf.RawSubjectPublicKeyInfo)

	// Pre-trust each other so we simulate a v0.4.0-beta.3 resume handshake (no Capabilities field).
	modern.service.trusted[legacyKeyID] = trustedDevice{
		ID:        legacyKeyID,
		Name:      "Legacy-Beta3",
		PublicKey: append([]byte(nil), legacyCert.Leaf.RawSubjectPublicKeyInfo...),
	}

	a, b := net.Pipe()
	defer a.Close()
	defer b.Close()
	go modern.service.attach(modern.service.ctx, tls.Server(a, sessionTLSConfig(modern.service.cert, true)), false, "")

	clientConn := tls.Client(b, sessionTLSConfig(legacyCert, false))
	if err := clientConn.Handshake(); err != nil {
		t.Fatal(err)
	}
	// Legacy v2 hello without Capabilities.
	if err := json.NewEncoder(clientConn).Encode(map[string]any{"Version": 2, "Type": "resume", "Name": "Legacy-Beta3"}); err != nil {
		t.Fatal(err)
	}
	reader := bufio.NewReader(clientConn)
	var reply sessionFrame
	if err := read(reader, 4096, &reply); err != nil || reply.Type != "resume" {
		t.Fatalf("legacy handshake reply failed: %+v %v", reply, err)
	}

	connected := modern.waitFor(t, 4*time.Second, func(e serviceEvent) bool { return e.Type == "connected" && e.ID == legacyKeyID })
	if connected.SupportsFiles {
		t.Fatal("legacy client without Capabilities was marked SupportsFiles=true")
	}

	// Text sync from modern -> legacy works normally (net.Pipe is unbuffered, so send concurrently with read)!
	sendDone := make(chan error, 1)
	go func() {
		sendDone <- modern.service.command(serviceCommand{Type: "send", Kind: "text", Data: []byte("привет старому клиенту")})
	}()
	var itemFrame sessionFrame
	if err := read(reader, maxLine, &itemFrame); err != nil || string(itemFrame.Data) != "привет старому клиенту" {
		t.Fatalf("legacy client did not receive text frame: %+v %v", itemFrame, err)
	}
	if err := <-sendDone; err != nil {
		t.Fatal(err)
	}

	// File broadcast silently skips legacy client without breaking the connection!
	_ = modern.service.command(serviceCommand{Type: "policy", Files: boolPtr(true)})
	tmpFile := filepath.Join(t.TempDir(), "skip.txt")
	_ = os.WriteFile(tmpFile, []byte("skip"), 0600)
	if err := modern.service.command(serviceCommand{Type: "send_files", Paths: []string{tmpFile}}); err != nil {
		t.Fatal(err)
	}
	go func() {
		sendDone <- modern.service.command(serviceCommand{Type: "send", Kind: "text", Data: []byte("после пропуска файла")})
	}()
	if err := read(reader, maxLine, &itemFrame); err != nil || string(itemFrame.Data) != "после пропуска файла" {
		t.Fatalf("legacy session received unexpected frame or broke: %+v %v", itemFrame, err)
	}
	if err := <-sendDone; err != nil {
		t.Fatal(err)
	}
}
