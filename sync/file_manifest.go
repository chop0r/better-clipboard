package main

import (
	"errors"
	"fmt"
	"io/fs"
	"math"
	"path/filepath"
	"strings"
	"unicode/utf8"
)

const maxTransferEntries = 10000
const maxTransferPathBytes = 1024

type fileEntry struct {
	Path      string `json:"path"`
	Directory bool   `json:"directory,omitempty"`
	Size      int64  `json:"size"`
}

type sourceEntry struct {
	fileEntry
	localPath string
}

// Parents must precede children so a receiver can create entries sequentially.
func validateFileManifest(entries []fileEntry) (int64, error) {
	if len(entries) == 0 || len(entries) > maxTransferEntries {
		return 0, errors.New("invalid number of transfer entries")
	}
	type knownEntry struct {
		name      string
		directory bool
	}
	known := make(map[string]knownEntry, len(entries))
	var total int64
	for _, entry := range entries {
		if len(entry.Path) > maxTransferPathBytes || entry.Size < 0 ||
			(entry.Directory && entry.Size != 0) || entry.Size > math.MaxInt64-total {
			return 0, errors.New("invalid transfer entry size")
		}
		for _, component := range strings.Split(entry.Path, "/") {
			if !portableComponent(component) {
				return 0, fmt.Errorf("invalid transfer path %q", entry.Path)
			}
		}
		if separator := strings.LastIndexByte(entry.Path, '/'); separator >= 0 {
			parent := entry.Path[:separator]
			previous := known[strings.ToLower(parent)]
			if !previous.directory || previous.name != parent {
				return 0, fmt.Errorf("missing transfer directory %q", parent)
			}
		}
		key := strings.ToLower(entry.Path)
		if _, exists := known[key]; exists {
			return 0, fmt.Errorf("duplicate transfer path %q", entry.Path)
		}
		known[key] = knownEntry{name: entry.Path, directory: entry.Directory}
		total += entry.Size
	}
	return total, nil
}

func portableComponent(name string) bool {
	if name == "" || !utf8.ValidString(name) || strings.HasSuffix(name, ".") ||
		strings.HasSuffix(name, " ") || strings.ContainsAny(name, "/\\:<>|\"?*") {
		return false
	}
	for _, r := range name {
		if r < 32 {
			return false
		}
	}
	stem, _, _ := strings.Cut(strings.ToUpper(name), ".")
	stem = strings.TrimRight(stem, " ")
	switch stem {
	case "CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$":
		return false
	}
	for _, prefix := range []string{"COM", "LPT"} {
		if suffix, ok := strings.CutPrefix(stem, prefix); ok &&
			utf8.RuneCountInString(suffix) == 1 && strings.Contains("123456789¹²³", suffix) {
			return false
		}
	}
	return true
}

// Only paths explicitly supplied by the local client are expanded.
func collectFileSources(paths []string) ([]sourceEntry, int64, error) {
	if len(paths) == 0 || len(paths) > maxTransferEntries {
		return nil, 0, errors.New("invalid number of copied paths")
	}
	var entries []sourceEntry
	var total int64
	seen := make(map[string]bool)
	for _, path := range paths {
		if !filepath.IsAbs(path) {
			return nil, 0, errors.New("copied paths must be absolute")
		}
		path = filepath.Clean(path)
		root := filepath.Base(path)
		if !portableComponent(root) {
			return nil, 0, fmt.Errorf("unsupported copied name %q", root)
		}
		err := filepath.WalkDir(path, func(current string, entry fs.DirEntry, walkErr error) error {
			if walkErr != nil {
				return walkErr
			}
			info, err := entry.Info()
			if err != nil {
				return err
			}
			mode := info.Mode()
			if !mode.IsRegular() && !mode.IsDir() {
				return fmt.Errorf("unsupported file type: %s", entry.Name())
			}
			if isFileReparsePoint(info) {
				return fmt.Errorf("reparse point is unsupported: %s", entry.Name())
			}
			if !portableComponent(entry.Name()) {
				return fmt.Errorf("unsupported copied name %q", entry.Name())
			}
			relative, err := filepath.Rel(path, current)
			if err != nil {
				return err
			}
			name := root
			if relative != "." {
				name += "/" + filepath.ToSlash(relative)
			}
			if len(name) > maxTransferPathBytes {
				return errors.New("transfer path is too long")
			}
			key := strings.ToLower(name)
			if len(entries) >= maxTransferEntries || seen[key] {
				return errors.New("too many entries or conflicting names in transfer")
			}
			seen[key] = true
			item := fileEntry{Path: name, Directory: mode.IsDir()}
			if !item.Directory {
				item.Size = info.Size()
				if item.Size < 0 || item.Size > math.MaxInt64-total {
					return errors.New("transfer size overflow")
				}
				total += item.Size
			}
			entries = append(entries, sourceEntry{fileEntry: item, localPath: current})
			return nil
		})
		if err != nil {
			return nil, 0, err
		}
	}
	return entries, total, nil
}
