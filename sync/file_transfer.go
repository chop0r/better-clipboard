package main

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"io"
	"os"
	"path/filepath"
	"time"
)

var errTransferCancelled = errors.New("transfer_cancelled")

const maxSavedRetries = 32
const progressEmitInterval = 180 * time.Millisecond

type retrySpec struct {
	peerID      string
	peerName    string
	sourcePaths []string
	title       string
	itemCount   int
	totalBytes  int64
}

type outgoingTransfer struct {
	id          string
	replacesID  string
	peerID      string
	peerName    string
	sourcePaths []string
	title       string
	itemCount   int
	totalBytes  int64
	counter     uint64
	ctx         context.Context
	cancel      context.CancelFunc
	acceptCh    chan sessionFrame
	resultCh    chan sessionFrame
	sessionDone <-chan struct{}
}

type incomingStageResult struct {
	filesDir string
	err      error
}

type incomingTransfer struct {
	id            string
	peerID        string
	peerName      string
	entries       []fileEntry
	title         string
	itemCount     int
	totalBytes    int64
	receivedBytes int64
	expectedRaw   int64
	rawReceived   int64
	counter       uint64
	startedAt     time.Time
	lastEmit      time.Time
	pw            *io.PipeWriter
	doneCh        chan incomingStageResult
	cancelled     bool
}

func newTransferID() (string, error) {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		return "", err
	}
	return hex.EncodeToString(b[:]), nil
}

func (s *deviceService) transferCacheDir() string {
	return filepath.Join(s.dir, "file-transfers")
}

func (s *deviceService) copyProtectedDirs() map[string]bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	out := make(map[string]bool, len(s.protectedReady))
	for k, v := range s.protectedReady {
		if v {
			out[k] = true
		}
	}
	return out
}

func (s *deviceService) saveRetrySpec(id string, spec retrySpec) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, exists := s.retrySpecs[id]; !exists {
		s.retryOrder = append(s.retryOrder, id)
		for len(s.retryOrder) > maxSavedRetries {
			oldest := s.retryOrder[0]
			s.retryOrder = s.retryOrder[1:]
			delete(s.retrySpecs, oldest)
		}
	}
	s.retrySpecs[id] = spec
}

func calcTransferRate(started time.Time, transferred, total int64) (speed int64, remaining int64) {
	elapsed := time.Since(started).Seconds()
	if elapsed < 0.05 || transferred <= 0 {
		return 0, -1
	}
	speed = int64(float64(transferred) / elapsed)
	if speed <= 0 {
		return 0, -1
	}
	if transferred >= total {
		return speed, 0
	}
	rem := (total - transferred + speed - 1) / speed
	return speed, rem
}

type framedChunkWriter struct {
	ctx        context.Context
	session    *pairedSession
	transferID string
	totalBytes int64
	buf        []byte
	rawSent    int64
	startedAt  time.Time
	lastEmit   time.Time
	onProgress func(sent int64, speed int64, eta int64)
}

func (w *framedChunkWriter) Write(p []byte) (int, error) {
	written := 0
	for len(p) > 0 {
		if w.ctx.Err() != nil {
			return written, errTransferCancelled
		}
		space := fileChunkSize - len(w.buf)
		take := len(p)
		if take > space {
			take = space
		}
		w.buf = append(w.buf, p[:take]...)
		p = p[take:]
		written += take
		if len(w.buf) == fileChunkSize {
			if err := w.flushChunk(); err != nil {
				return written, err
			}
		}
	}
	return written, nil
}

func (w *framedChunkWriter) Flush() error {
	if len(w.buf) == 0 {
		return nil
	}
	return w.flushChunk()
}

func (w *framedChunkWriter) flushChunk() error {
	if w.ctx.Err() != nil {
		return errTransferCancelled
	}
	payload := append([]byte(nil), w.buf...)
	w.buf = w.buf[:0]
	err := w.session.sendFrame(sessionFrame{
		Version:    2,
		Type:       "file_chunk",
		TransferID: w.transferID,
		Data:       payload,
	}, 30*time.Second)
	if err != nil {
		if w.ctx.Err() != nil {
			return errTransferCancelled
		}
		return errors.New("connection_lost")
	}
	w.rawSent += int64(len(payload))
	visible := w.rawSent
	if visible > w.totalBytes {
		visible = w.totalBytes
	}
	now := time.Now()
	if w.onProgress != nil && (now.Sub(w.lastEmit) >= progressEmitInterval || visible == w.totalBytes) {
		w.lastEmit = now
		speed, eta := calcTransferRate(w.startedAt, visible, w.totalBytes)
		w.onProgress(visible, speed, eta)
	}
	return nil
}

func (s *deviceService) startFileTransfers(targetPeerID string, paths []string, replacesID string) error {
	if len(paths) == 0 {
		return errors.New("no files selected for transfer")
	}
	// Automatic broadcast must never re-send files staged in our own incoming transfer cache.
	if targetPeerID == "" && isPathInTransferCache(s.transferCacheDir(), paths) {
		return nil
	}

	s.mu.Lock()
	if s.mode == "offline" || !s.filesEnabled {
		s.mu.Unlock()
		if targetPeerID != "" {
			return errors.New("file sharing is disabled")
		}
		return nil
	}
	type targetSession struct {
		session     *pairedSession
		sessionDone <-chan struct{}
	}
	var targets []targetSession
	if targetPeerID != "" {
		if td, ok := s.trusted[targetPeerID]; ok && td.Paused {
			s.mu.Unlock()
			return errors.New("device is paused")
		}
		peer := s.peers[targetPeerID]
		if peer == nil {
			s.mu.Unlock()
			return errors.New("no connected destination")
		}
		if !peer.supportsFiles {
			s.mu.Unlock()
			return errors.New("peer does not support file transfer")
		}
		targets = append(targets, targetSession{session: peer, sessionDone: s.peerDone[targetPeerID]})
	} else if s.mode == "online" {
		for id, peer := range s.peers {
			if !s.trusted[id].Paused && peer.supportsFiles {
				targets = append(targets, targetSession{session: peer, sessionDone: s.peerDone[id]})
			}
		}
	}
	if len(targets) == 0 {
		s.mu.Unlock()
		return nil
	}
	serviceCtx := s.ctx
	s.mu.Unlock()

	cleanPaths := make([]string, len(paths))
	copy(cleanPaths, paths)
	sources, totalBytes, err := collectFileSources(cleanPaths)
	if err != nil {
		return err
	}
	manifest := make([]fileEntry, len(sources))
	for i, src := range sources {
		manifest[i] = src.fileEntry
	}
	title, itemCount := transferTitle(manifest)

	s.mu.Lock()
	if s.ctx != serviceCtx || s.mode == "offline" || !s.filesEnabled {
		s.mu.Unlock()
		return nil
	}
	if s.clock >= 1<<62 {
		s.mu.Unlock()
		return errors.New("clipboard clock exhausted")
	}
	s.clock++
	counter := s.clock
	s.latest = itemVersion{Counter: counter, Origin: s.id}
	clockErr := s.saveClock()
	if clockErr != nil {
		s.mu.Unlock()
		return clockErr
	}

	var transfers []*outgoingTransfer
	var sessions []*pairedSession
	for idx, target := range targets {
		tid, idErr := newTransferID()
		if idErr != nil {
			s.mu.Unlock()
			return idErr
		}
		tctx, tcancel := context.WithCancel(serviceCtx)
		rep := ""
		if idx == 0 {
			rep = replacesID
		}
		tr := &outgoingTransfer{
			id:          tid,
			replacesID:  rep,
			peerID:      target.session.peer.ID,
			peerName:    target.session.peer.Name,
			sourcePaths: cleanPaths,
			title:       title,
			itemCount:   itemCount,
			totalBytes:  totalBytes,
			counter:     counter,
			ctx:         tctx,
			cancel:      tcancel,
			acceptCh:    make(chan sessionFrame, 1),
			resultCh:    make(chan sessionFrame, 1),
			sessionDone: target.sessionDone,
		}
		s.outgoing[tid] = tr
		transfers = append(transfers, tr)
		sessions = append(sessions, target.session)
	}
	s.mu.Unlock()

	for i, tr := range transfers {
		s.saveRetrySpec(tr.id, retrySpec{
			peerID:      tr.peerID,
			peerName:    tr.peerName,
			sourcePaths: cleanPaths,
			title:       tr.title,
			itemCount:   tr.itemCount,
			totalBytes:  tr.totalBytes,
		})
		go s.runOutgoingFileTransfer(sessions[i], tr, sources, manifest)
	}
	return nil
}

func (s *deviceService) runOutgoingFileTransfer(session *pairedSession, tr *outgoingTransfer, sources []sourceEntry, manifest []fileEntry) {
	defer func() {
		tr.cancel()
		s.mu.Lock()
		delete(s.outgoing, tr.id)
		s.mu.Unlock()
	}()

	emitState := func(state string, sent, speed, eta int64, canCancel, canRetry bool, errText string) {
		s.emit(serviceEvent{
			Type:             "file_transfer",
			TransferID:       tr.id,
			ReplacesID:       tr.replacesID,
			Direction:        "outgoing",
			State:            state,
			ID:               tr.peerID,
			Name:             tr.peerName,
			Title:            tr.title,
			ItemCount:        tr.itemCount,
			TransferredBytes: sent,
			TotalBytes:       tr.totalBytes,
			SpeedBytesPerSec: speed,
			RemainingSeconds: eta,
			CanCancel:        canCancel,
			CanRetry:         canRetry,
			Text:             errText,
		})
		// Only send ReplacesID on the first event for this replacement transfer.
		tr.replacesID = ""
	}

	emitState("starting", 0, 0, -1, true, false, "")

	select {
	case s.transferSlots <- struct{}{}:
		defer func() { <-s.transferSlots }()
	case <-tr.ctx.Done():
		emitState("cancelled", 0, 0, -1, false, true, "")
		return
	case <-tr.sessionDone:
		emitState("failed", 0, 0, -1, false, true, "connection_lost")
		return
	}

	err := session.sendFrame(sessionFrame{
		Version:    2,
		Type:       "file_offer",
		TransferID: tr.id,
		Counter:    tr.counter,
		TotalBytes: tr.totalBytes,
		Entries:    manifest,
	}, 30*time.Second)
	if err != nil {
		if tr.ctx.Err() != nil {
			emitState("cancelled", 0, 0, -1, false, true, "")
		} else {
			emitState("failed", 0, 0, -1, false, true, "connection_lost")
		}
		return
	}

	offerTimer := time.NewTimer(30 * time.Second)
	var accept sessionFrame
	select {
	case accept = <-tr.acceptCh:
		offerTimer.Stop()
	case <-tr.ctx.Done():
		offerTimer.Stop()
		_ = session.sendFrame(sessionFrame{Version: 2, Type: "file_cancel", TransferID: tr.id}, 5*time.Second)
		emitState("cancelled", 0, 0, -1, false, true, "")
		return
	case <-tr.sessionDone:
		offerTimer.Stop()
		emitState("failed", 0, 0, -1, false, true, "connection_lost")
		return
	case <-offerTimer.C:
		_ = session.sendFrame(sessionFrame{Version: 2, Type: "file_cancel", TransferID: tr.id}, 5*time.Second)
		emitState("failed", 0, 0, -1, false, true, "offer_timeout")
		return
	}

	if !accept.Approved {
		reason := accept.Error
		if reason == "" {
			reason = "rejected"
		}
		emitState("failed", 0, 0, -1, false, true, reason)
		return
	}

	startedAt := time.Now()
	emitState("transferring", 0, 0, -1, true, false, "")
	var lastSent int64
	writer := &framedChunkWriter{
		ctx:        tr.ctx,
		session:    session,
		transferID: tr.id,
		totalBytes: tr.totalBytes,
		buf:        make([]byte, 0, fileChunkSize),
		startedAt:  startedAt,
		lastEmit:   startedAt,
		onProgress: func(sent, speed, eta int64) {
			lastSent = sent
			emitState("transferring", sent, speed, eta, true, false, "")
		},
	}

	streamErr := sendFileTree(writer, sources)
	if streamErr == nil {
		streamErr = writer.Flush()
	}
	if streamErr != nil {
		_ = session.sendFrame(sessionFrame{Version: 2, Type: "file_cancel", TransferID: tr.id}, 5*time.Second)
		if errors.Is(streamErr, errTransferCancelled) || tr.ctx.Err() != nil {
			emitState("cancelled", lastSent, 0, -1, false, true, "")
		} else {
			emitState("failed", lastSent, 0, -1, false, true, streamErr.Error())
		}
		return
	}

	if err := session.sendFrame(sessionFrame{Version: 2, Type: "file_end", TransferID: tr.id}, 15*time.Second); err != nil {
		if tr.ctx.Err() != nil {
			emitState("cancelled", lastSent, 0, -1, false, true, "")
		} else {
			emitState("failed", lastSent, 0, -1, false, true, "connection_lost")
		}
		return
	}

	resultTimer := time.NewTimer(60 * time.Second)
	defer resultTimer.Stop()
	select {
	case result := <-tr.resultCh:
		if result.Approved {
			speed, _ := calcTransferRate(startedAt, tr.totalBytes, tr.totalBytes)
			emitState("sent", tr.totalBytes, speed, 0, false, true, "")
		} else {
			reason := result.Error
			if reason == "" {
				reason = "verification_failed"
			}
			emitState("failed", lastSent, 0, -1, false, true, reason)
		}
	case <-tr.ctx.Done():
		_ = session.sendFrame(sessionFrame{Version: 2, Type: "file_cancel", TransferID: tr.id}, 5*time.Second)
		emitState("cancelled", lastSent, 0, -1, false, true, "")
	case <-tr.sessionDone:
		emitState("failed", lastSent, 0, -1, false, true, "connection_lost")
	case <-resultTimer.C:
		emitState("failed", lastSent, 0, -1, false, true, "verification_timeout")
	}
}

func (s *deviceService) cancelTransferCommand(transferID string) error {
	if transferID == "" {
		return nil
	}
	s.mu.Lock()
	out := s.outgoing[transferID]
	inc := s.incoming[transferID]
	var peerSession *pairedSession
	if inc != nil {
		delete(s.incoming, transferID)
		inc.cancelled = true
		peerSession = s.peers[inc.peerID]
	}
	s.mu.Unlock()

	if out != nil {
		out.cancel()
	}
	if inc != nil {
		_ = inc.pw.CloseWithError(errTransferCancelled)
		<-inc.doneCh
		if peerSession != nil {
			_ = peerSession.sendFrame(sessionFrame{Version: 2, Type: "file_cancel", TransferID: transferID}, 5*time.Second)
		}
		s.emit(serviceEvent{
			Type:             "file_transfer",
			TransferID:       inc.id,
			Direction:        "incoming",
			State:            "cancelled",
			ID:               inc.peerID,
			Name:             inc.peerName,
			Title:            inc.title,
			ItemCount:        inc.itemCount,
			TransferredBytes: inc.receivedBytes,
			TotalBytes:       inc.totalBytes,
			RemainingSeconds: -1,
		})
	}
	return nil
}

func (s *deviceService) retryTransferCommand(transferID string) error {
	s.mu.Lock()
	spec, ok := s.retrySpecs[transferID]
	if !ok {
		s.mu.Unlock()
		return errors.New("transfer cannot be retried")
	}
	mode := s.mode
	filesOn := s.filesEnabled
	td, trusted := s.trusted[spec.peerID]
	peer := s.peers[spec.peerID]
	s.mu.Unlock()

	emitRetryFailure := func(reason string) error {
		s.emit(serviceEvent{
			Type:             "file_transfer",
			TransferID:       transferID,
			Direction:        "outgoing",
			State:            "failed",
			ID:               spec.peerID,
			Name:             spec.peerName,
			Title:            spec.title,
			ItemCount:        spec.itemCount,
			TransferredBytes: 0,
			TotalBytes:       spec.totalBytes,
			RemainingSeconds: -1,
			CanRetry:         true,
			Text:             reason,
		})
		return nil
	}

	if mode == "offline" || !filesOn {
		return emitRetryFailure("files_disabled")
	}
	if !trusted || td.Paused {
		return emitRetryFailure("device_paused")
	}
	if peer == nil {
		return emitRetryFailure("connection_lost")
	}
	return s.startFileTransfers(spec.peerID, spec.sourcePaths, transferID)
}

func (s *deviceService) handleIncomingFileFrame(ctx context.Context, session *pairedSession, frame sessionFrame) {
	peerID := session.peer.ID
	peerName := session.peer.Name

	switch frame.Type {
	case "file_accept":
		s.mu.Lock()
		out := s.outgoing[frame.TransferID]
		s.mu.Unlock()
		if out != nil && out.peerID == peerID {
			select {
			case out.acceptCh <- frame:
			default:
			}
		}

	case "file_result":
		s.mu.Lock()
		out := s.outgoing[frame.TransferID]
		s.mu.Unlock()
		if out != nil && out.peerID == peerID {
			select {
			case out.resultCh <- frame:
			default:
			}
		}

	case "file_cancel":
		s.mu.Lock()
		out := s.outgoing[frame.TransferID]
		inc := s.incoming[frame.TransferID]
		if inc != nil && inc.peerID == peerID {
			delete(s.incoming, frame.TransferID)
			inc.cancelled = true
		} else {
			inc = nil
		}
		s.mu.Unlock()
		if out != nil && out.peerID == peerID {
			out.cancel()
		}
		if inc != nil {
			_ = inc.pw.CloseWithError(errTransferCancelled)
			<-inc.doneCh
			s.emit(serviceEvent{
				Type:             "file_transfer",
				TransferID:       inc.id,
				Direction:        "incoming",
				State:            "cancelled",
				ID:               inc.peerID,
				Name:             inc.peerName,
				Title:            inc.title,
				ItemCount:        inc.itemCount,
				TransferredBytes: inc.receivedBytes,
				TotalBytes:       inc.totalBytes,
				RemainingSeconds: -1,
			})
		}

	case "file_offer":
		s.mu.Lock()
		td, trusted := s.trusted[peerID]
		active := s.ctx == ctx && s.mode != "offline"
		filesOn := s.filesEnabled
		_, duplicate := s.incoming[frame.TransferID]
		s.mu.Unlock()

		reject := func(code string) {
			_ = session.sendFrame(sessionFrame{
				Version:    2,
				Type:       "file_accept",
				TransferID: frame.TransferID,
				Approved:   false,
				Error:      code,
			}, 15*time.Second)
		}
		if !trusted || !active || td.Paused {
			reject("device_paused")
			return
		}
		if !filesOn {
			reject("files_disabled")
			return
		}
		if duplicate {
			reject("duplicate_transfer")
			return
		}
		verifiedTotal, err := validateFileManifest(frame.Entries)
		if err != nil || verifiedTotal != frame.TotalBytes {
			reject("invalid_manifest")
			return
		}
		title, itemCount := transferTitle(frame.Entries)
		cacheDir := s.transferCacheDir()
		if spaceErr := prepareCacheSpace(cacheDir, verifiedTotal, s.copyProtectedDirs()); spaceErr != nil {
			code := "cache_error"
			if errors.Is(spaceErr, errInsufficientDiskSpace) {
				code = "insufficient_space"
			}
			reject(code)
			s.emit(serviceEvent{
				Type:             "file_transfer",
				TransferID:       frame.TransferID,
				Direction:        "incoming",
				State:            "failed",
				ID:               peerID,
				Name:             peerName,
				Title:            title,
				ItemCount:        itemCount,
				TotalBytes:       verifiedTotal,
				RemainingSeconds: -1,
				Text:             code,
			})
			return
		}

		var regularFiles int64
		for _, e := range frame.Entries {
			if !e.Directory {
				regularFiles++
			}
		}
		expectedRaw := verifiedTotal + regularFiles*sha256.Size
		pr, pw := io.Pipe()
		doneCh := make(chan incomingStageResult, 1)
		entriesCopy := append([]fileEntry(nil), frame.Entries...)
		now := time.Now()
		inc := &incomingTransfer{
			id:          frame.TransferID,
			peerID:      peerID,
			peerName:    peerName,
			entries:     entriesCopy,
			title:       title,
			itemCount:   itemCount,
			totalBytes:  verifiedTotal,
			expectedRaw: expectedRaw,
			counter:     frame.Counter,
			startedAt:   now,
			lastEmit:    now,
			pw:          pw,
			doneCh:      doneCh,
		}

		s.mu.Lock()
		if s.ctx != ctx || s.mode == "offline" || !s.filesEnabled || s.trusted[peerID].Paused {
			s.mu.Unlock()
			_ = pw.Close()
			_ = pr.Close()
			reject("cancelled")
			return
		}
		// Advance the Lamport clock upon offer arrival so any local copy made
		// while the stream is downloading gets a strictly higher counter.
		if frame.Counter > s.clock {
			s.clock = frame.Counter
			_ = s.saveClock()
		}
		s.incoming[inc.id] = inc
		s.mu.Unlock()

		go func() {
			filesDir, stageErr := receiveFileTree(cacheDir, entriesCopy, pr)
			if stageErr != nil {
				_ = pr.CloseWithError(stageErr)
			} else {
				_ = pr.Close()
			}
			doneCh <- incomingStageResult{filesDir: filesDir, err: stageErr}
		}()

		s.emit(serviceEvent{
			Type:             "file_transfer",
			TransferID:       inc.id,
			Direction:        "incoming",
			State:            "transferring",
			ID:               peerID,
			Name:             peerName,
			Title:            inc.title,
			ItemCount:        inc.itemCount,
			TransferredBytes: 0,
			TotalBytes:       inc.totalBytes,
			RemainingSeconds: -1,
			CanCancel:        true,
		})
		if err := session.sendFrame(sessionFrame{
			Version:    2,
			Type:       "file_accept",
			TransferID: inc.id,
			Approved:   true,
		}, 15*time.Second); err != nil {
			s.abortIncomingForPeer(peerID, "connection_lost")
		}

	case "file_chunk":
		s.mu.Lock()
		inc := s.incoming[frame.TransferID]
		if inc != nil && inc.peerID != peerID {
			inc = nil
		}
		s.mu.Unlock()
		if inc == nil {
			return
		}
		if inc.rawReceived+int64(len(frame.Data)) > inc.expectedRaw {
			s.failIncomingTransfer(session, inc, "stream_overflow")
			return
		}
		if _, err := inc.pw.Write(frame.Data); err != nil {
			s.mu.Lock()
			_, stillTracked := s.incoming[inc.id]
			if stillTracked {
				delete(s.incoming, inc.id)
			}
			cancelled := inc.cancelled
			s.mu.Unlock()
			if stillTracked && !cancelled {
				res := <-inc.doneCh
				reason := "verification_failed"
				if res.err != nil {
					reason = res.err.Error()
				}
				_ = session.sendFrame(sessionFrame{Version: 2, Type: "file_result", TransferID: inc.id, Approved: false, Error: reason}, 10*time.Second)
				s.emit(serviceEvent{
					Type:             "file_transfer",
					TransferID:       inc.id,
					Direction:        "incoming",
					State:            "failed",
					ID:               peerID,
					Name:             peerName,
					Title:            inc.title,
					ItemCount:        inc.itemCount,
					TransferredBytes: inc.receivedBytes,
					TotalBytes:       inc.totalBytes,
					RemainingSeconds: -1,
					Text:             reason,
				})
			}
			return
		}
		inc.rawReceived += int64(len(frame.Data))
		visible := inc.rawReceived
		if visible > inc.totalBytes {
			visible = inc.totalBytes
		}
		inc.receivedBytes = visible
		now := time.Now()
		if now.Sub(inc.lastEmit) >= progressEmitInterval {
			inc.lastEmit = now
			speed, eta := calcTransferRate(inc.startedAt, visible, inc.totalBytes)
			s.emit(serviceEvent{
				Type:             "file_transfer",
				TransferID:       inc.id,
				Direction:        "incoming",
				State:            "transferring",
				ID:               peerID,
				Name:             peerName,
				Title:            inc.title,
				ItemCount:        inc.itemCount,
				TransferredBytes: visible,
				TotalBytes:       inc.totalBytes,
				SpeedBytesPerSec: speed,
				RemainingSeconds: eta,
				CanCancel:        true,
			})
		}

	case "file_end":
		s.mu.Lock()
		inc := s.incoming[frame.TransferID]
		if inc != nil && inc.peerID == peerID {
			delete(s.incoming, frame.TransferID)
		} else {
			inc = nil
		}
		s.mu.Unlock()
		if inc == nil {
			return
		}
		_ = inc.pw.Close()
		res := <-inc.doneCh
		if res.err != nil {
			reason := res.err.Error()
			_ = session.sendFrame(sessionFrame{
				Version:    2,
				Type:       "file_result",
				TransferID: inc.id,
				Approved:   false,
				Error:      reason,
			}, 15*time.Second)
			s.emit(serviceEvent{
				Type:             "file_transfer",
				TransferID:       inc.id,
				Direction:        "incoming",
				State:            "failed",
				ID:               peerID,
				Name:             peerName,
				Title:            inc.title,
				ItemCount:        inc.itemCount,
				TransferredBytes: inc.receivedBytes,
				TotalBytes:       inc.totalBytes,
				RemainingSeconds: -1,
				Text:             reason,
			})
			return
		}

		readyDirPath := filepath.Dir(res.filesDir)
		readyName := filepath.Base(readyDirPath)
		topPaths := topLevelStagedPaths(res.filesDir, inc.entries)

		s.mu.Lock()
		td, trusted := s.trusted[peerID]
		active := s.ctx == ctx && s.mode != "offline" && s.filesEnabled && trusted && !td.Paused
		version := itemVersion{Counter: inc.counter, Origin: peerID}
		apply := active && s.mode == "online" && version.newer(s.latest)
		var clockErr error
		if active {
			if inc.counter > s.clock {
				s.clock = inc.counter
			}
			if version.newer(s.latest) {
				s.latest = version
			}
			clockErr = s.saveClock()
			if apply {
				s.protectedReady[readyName] = true
			}
		}
		s.mu.Unlock()

		if !active || clockErr != nil {
			_ = os.RemoveAll(readyDirPath)
			_ = session.sendFrame(sessionFrame{
				Version:    2,
				Type:       "file_result",
				TransferID: inc.id,
				Approved:   false,
				Error:      "cancelled",
			}, 10*time.Second)
			return
		}

		_ = session.sendFrame(sessionFrame{
			Version:    2,
			Type:       "file_result",
			TransferID: inc.id,
			Approved:   true,
		}, 15*time.Second)

		speed, _ := calcTransferRate(inc.startedAt, inc.totalBytes, inc.totalBytes)
		s.emit(serviceEvent{
			Type:             "file_transfer",
			TransferID:       inc.id,
			Direction:        "incoming",
			State:            "ready",
			ID:               peerID,
			Name:             peerName,
			Title:            inc.title,
			ItemCount:        inc.itemCount,
			TransferredBytes: inc.totalBytes,
			TotalBytes:       inc.totalBytes,
			SpeedBytesPerSec: speed,
			RemainingSeconds: 0,
			Apply:            apply,
			Paths:            topPaths,
		})
	}
}

func (s *deviceService) failIncomingTransfer(session *pairedSession, inc *incomingTransfer, reason string) {
	s.mu.Lock()
	_, tracked := s.incoming[inc.id]
	if tracked {
		delete(s.incoming, inc.id)
	}
	s.mu.Unlock()
	if !tracked {
		return
	}
	_ = inc.pw.CloseWithError(errors.New(reason))
	<-inc.doneCh
	_ = session.sendFrame(sessionFrame{
		Version:    2,
		Type:       "file_result",
		TransferID: inc.id,
		Approved:   false,
		Error:      reason,
	}, 10*time.Second)
	s.emit(serviceEvent{
		Type:             "file_transfer",
		TransferID:       inc.id,
		Direction:        "incoming",
		State:            "failed",
		ID:               inc.peerID,
		Name:             inc.peerName,
		Title:            inc.title,
		ItemCount:        inc.itemCount,
		TransferredBytes: inc.receivedBytes,
		TotalBytes:       inc.totalBytes,
		RemainingSeconds: -1,
		Text:             reason,
	})
}

func (s *deviceService) abortIncomingForPeer(peerID string, reason string) {
	s.mu.Lock()
	var list []*incomingTransfer
	for id, inc := range s.incoming {
		if peerID == "" || inc.peerID == peerID {
			delete(s.incoming, id)
			list = append(list, inc)
		}
	}
	s.mu.Unlock()
	for _, inc := range list {
		_ = inc.pw.CloseWithError(errors.New(reason))
		<-inc.doneCh
		state := "failed"
		text := reason
		if reason == "cancelled" {
			state = "cancelled"
			text = ""
		}
		s.emit(serviceEvent{
			Type:             "file_transfer",
			TransferID:       inc.id,
			Direction:        "incoming",
			State:            state,
			ID:               inc.peerID,
			Name:             inc.peerName,
			Title:            inc.title,
			ItemCount:        inc.itemCount,
			TransferredBytes: inc.receivedBytes,
			TotalBytes:       inc.totalBytes,
			RemainingSeconds: -1,
			Text:             text,
		})
	}
}

func (s *deviceService) cancelTransfersForPeer(peerID string) {
	s.mu.Lock()
	var outs []*outgoingTransfer
	for _, out := range s.outgoing {
		if peerID == "" || out.peerID == peerID {
			outs = append(outs, out)
		}
	}
	s.mu.Unlock()
	for _, out := range outs {
		out.cancel()
	}
	s.abortIncomingForPeer(peerID, "cancelled")
}
