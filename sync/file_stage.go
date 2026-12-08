package main

import (
	"crypto/sha256"
	"errors"
	"io"
	"os"
	"path/filepath"
	"strings"
)

const pendingTransferPrefix = "partial-"

// cacheDir belongs exclusively to the running helper (see state locking).
// Completed directories are preserved for clipboard consumers.
func cleanPartialTransfers(cacheDir string) error {
	cache, err := os.OpenRoot(cacheDir)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	defer cache.Close()
	directory, err := cache.Open(".")
	if err != nil {
		return err
	}
	defer directory.Close()
	entries, err := directory.ReadDir(-1)
	if err != nil {
		return err
	}
	for _, entry := range entries {
		if strings.HasPrefix(entry.Name(), pendingTransferPrefix) {
			if err := cache.RemoveAll(entry.Name()); err != nil {
				return err
			}
		}
	}
	return nil
}

// receiveFileTree takes a manifest already decoded from the peer. The stream
// supplies each regular file's exact bytes followed by its SHA-256 digest.
// On failure the complete staging directory is discarded.
func receiveFileTree(cacheDir string, entries []fileEntry, source io.Reader) (result string, err error) {
	if _, err := validateFileManifest(entries); err != nil {
		return "", err
	}
	if err := os.MkdirAll(cacheDir, 0700); err != nil {
		return "", err
	}
	pending, err := os.MkdirTemp(cacheDir, pendingTransferPrefix)
	if err != nil {
		return "", err
	}
	defer func() {
		if result == "" {
			err = errors.Join(err, os.RemoveAll(pending))
		}
	}()
	root, err := os.OpenRoot(pending)
	if err != nil {
		return "", err
	}
	for _, entry := range entries {
		if err := receiveFileEntry(root, entry, source); err != nil {
			return "", errors.Join(err, root.Close())
		}
	}
	if err := root.Close(); err != nil {
		return "", err
	}
	// Reserve the completed name exclusively before moving the payload under it.
	ready, err := os.MkdirTemp(cacheDir, "ready-")
	if err != nil {
		return "", err
	}
	result = filepath.Join(ready, "files")
	if err := os.Rename(pending, result); err != nil {
		return "", errors.Join(err, os.Remove(ready))
	}
	return result, nil
}

func receiveFileEntry(root *os.Root, entry fileEntry, source io.Reader) error {
	name := filepath.FromSlash(entry.Path)
	if entry.Directory {
		return root.Mkdir(name, 0700)
	}
	file, err := root.OpenFile(name, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if err != nil {
		return err
	}
	hash := sha256.New()
	_, copyErr := io.CopyN(io.MultiWriter(file, hash), source, entry.Size)
	if err := errors.Join(copyErr, file.Close()); err != nil {
		return err
	}
	var expected [sha256.Size]byte
	if _, err := io.ReadFull(source, expected[:]); err != nil {
		return err
	}
	var actual [sha256.Size]byte
	copy(actual[:], hash.Sum(nil))
	if actual != expected {
		return errors.New("file checksum mismatch")
	}
	return nil
}
