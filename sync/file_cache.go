package main

import (
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"time"
)

const (
	readyTransferPrefix        = "ready-"
	defaultMaxReadyCacheBytes  = int64(8) << 30 // 8 GiB
	defaultMaxReadyCacheAge    = 24 * time.Hour
	defaultMinFreeDiskBytes    = uint64(512) << 20 // 512 MiB
)

var errInsufficientDiskSpace = errors.New("insufficient_space")

type cacheLimits struct {
	maxBytes     int64
	maxAge       time.Duration
	minFreeBytes uint64
}

func currentCacheLimits() cacheLimits {
	limits := cacheLimits{
		maxBytes:     defaultMaxReadyCacheBytes,
		maxAge:       defaultMaxReadyCacheAge,
		minFreeBytes: defaultMinFreeDiskBytes,
	}
	if raw := os.Getenv("BC_CACHE_MAX_BYTES"); raw != "" {
		if v, err := strconv.ParseInt(raw, 10, 64); err == nil && v >= 0 {
			limits.maxBytes = v
		}
	}
	if raw := os.Getenv("BC_CACHE_MAX_AGE_MS"); raw != "" {
		if v, err := strconv.ParseInt(raw, 10, 64); err == nil && v >= 0 {
			limits.maxAge = time.Duration(v) * time.Millisecond
		}
	}
	if raw := os.Getenv("BC_MIN_FREE_BYTES"); raw != "" {
		if v, err := strconv.ParseUint(raw, 10, 64); err == nil {
			limits.minFreeBytes = v
		}
	}
	return limits
}

func normalizeComparePath(p string) string {
	clean := filepath.Clean(p)
	if resolved, err := filepath.EvalSymlinks(clean); err == nil {
		clean = filepath.Clean(resolved)
	}
	if runtime.GOOS == "windows" || runtime.GOOS == "darwin" {
		clean = strings.ToLower(clean)
	}
	return clean
}

// readyDirForPath returns the "ready-*" directory name if targetPath resides inside cacheDir/ready-*/...
func readyDirForPath(cacheDir, targetPath string) string {
	if cacheDir == "" || targetPath == "" || !filepath.IsAbs(targetPath) {
		return ""
	}
	base := normalizeComparePath(cacheDir)
	target := normalizeComparePath(targetPath)
	prefix := base + string(filepath.Separator)
	if !strings.HasPrefix(target, prefix) {
		return ""
	}
	rest := filepath.Clean(targetPath)
	if resolvedBase, err := filepath.EvalSymlinks(filepath.Clean(cacheDir)); err == nil {
		if resolvedTarget, err2 := filepath.EvalSymlinks(rest); err2 == nil {
			if rel, err3 := filepath.Rel(resolvedBase, resolvedTarget); err3 == nil {
				first, _, _ := strings.Cut(filepath.ToSlash(rel), "/")
				if strings.HasPrefix(first, readyTransferPrefix) {
					return first
				}
			}
		}
	}
	if rel, err := filepath.Rel(filepath.Clean(cacheDir), rest); err == nil {
		first, _, _ := strings.Cut(filepath.ToSlash(rel), "/")
		if strings.HasPrefix(first, readyTransferPrefix) {
			return first
		}
	}
	// Fallback case-insensitive suffix peel using original directory entries.
	entries, err := os.ReadDir(cacheDir)
	if err != nil {
		return ""
	}
	afterBase := target[len(prefix):]
	firstLower, _, _ := strings.Cut(filepath.ToSlash(afterBase), "/")
	for _, entry := range entries {
		if entry.IsDir() && strings.HasPrefix(entry.Name(), readyTransferPrefix) && strings.EqualFold(entry.Name(), firstLower) {
			return entry.Name()
		}
	}
	return ""
}

func isPathInTransferCache(cacheDir string, paths []string) bool {
	if cacheDir == "" || len(paths) == 0 {
		return false
	}
	base := normalizeComparePath(cacheDir)
	prefix := base + string(filepath.Separator)
	for _, p := range paths {
		if p == "" {
			continue
		}
		norm := normalizeComparePath(p)
		if norm == base || strings.HasPrefix(norm, prefix) {
			return true
		}
	}
	return false
}

func topLevelStagedPaths(filesDir string, entries []fileEntry) []string {
	var top []string
	seen := make(map[string]bool)
	for _, entry := range entries {
		if !strings.Contains(entry.Path, "/") {
			key := strings.ToLower(entry.Path)
			if !seen[key] {
				seen[key] = true
				top = append(top, filepath.Join(filesDir, filepath.FromSlash(entry.Path)))
			}
		}
	}
	return top
}

func transferTitle(entries []fileEntry) (string, int) {
	var first string
	count := 0
	seen := make(map[string]bool)
	for _, entry := range entries {
		root, _, _ := strings.Cut(entry.Path, "/")
		key := strings.ToLower(root)
		if root != "" && !seen[key] {
			seen[key] = true
			if count == 0 {
				first = root
			}
			count++
		}
	}
	if count <= 1 {
		return first, count
	}
	return fmt.Sprintf("%s (+%d)", first, count-1), count
}

func transferTitleFromPaths(paths []string) (string, int) {
	var first string
	count := 0
	for _, p := range paths {
		base := filepath.Base(filepath.Clean(p))
		if base == "" || base == "." || base == string(filepath.Separator) {
			continue
		}
		if count == 0 {
			first = base
		}
		count++
	}
	if count <= 1 {
		return first, count
	}
	return fmt.Sprintf("%s (+%d)", first, count-1), count
}

type readyCacheEntry struct {
	name    string
	modTime time.Time
	size    int64
}

func directorySize(path string) int64 {
	var total int64
	_ = filepath.WalkDir(path, func(_ string, d fs.DirEntry, err error) error {
		if err != nil || d.IsDir() {
			return nil
		}
		if info, infoErr := d.Info(); infoErr == nil && info.Size() > 0 {
			total += info.Size()
		}
		return nil
	})
	return total
}

func pruneReadyCache(cacheDir string, neededBytes int64, protected map[string]bool) error {
	return pruneReadyCacheWithLimits(cacheDir, neededBytes, protected, currentCacheLimits(), time.Now())
}

func pruneReadyCacheWithLimits(cacheDir string, neededBytes int64, protected map[string]bool, limits cacheLimits, now time.Time) error {
	cache, err := os.OpenRoot(cacheDir)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	defer cache.Close()
	dir, err := cache.Open(".")
	if err != nil {
		return err
	}
	rawEntries, err := dir.ReadDir(-1)
	dir.Close()
	if err != nil {
		return err
	}

	var totalBytes int64
	var evictable []readyCacheEntry
	for _, entry := range rawEntries {
		name := entry.Name()
		if !entry.IsDir() || !strings.HasPrefix(name, readyTransferPrefix) {
			continue
		}
		info, infoErr := entry.Info()
		if infoErr != nil {
			continue
		}
		fullPath := filepath.Join(cacheDir, name)
		size := directorySize(fullPath)
		modTime := info.ModTime()
		if !protected[name] && limits.maxAge > 0 && now.Sub(modTime) > limits.maxAge {
			_ = cache.RemoveAll(name)
			continue
		}
		totalBytes += size
		if !protected[name] {
			evictable = append(evictable, readyCacheEntry{name: name, modTime: modTime, size: size})
		}
	}

	sort.Slice(evictable, func(i, j int) bool {
		if evictable[i].modTime.Equal(evictable[j].modTime) {
			return evictable[i].name < evictable[j].name
		}
		return evictable[i].modTime.Before(evictable[j].modTime)
	})

	for _, candidate := range evictable {
		if totalBytes+neededBytes <= limits.maxBytes {
			break
		}
		if removeErr := cache.RemoveAll(candidate.name); removeErr == nil {
			totalBytes -= candidate.size
		}
	}
	return nil
}

func prepareCacheSpace(cacheDir string, neededBytes int64, protected map[string]bool) error {
	if neededBytes < 0 {
		return errors.New("invalid transfer size")
	}
	if err := os.MkdirAll(cacheDir, 0700); err != nil {
		return err
	}
	limits := currentCacheLimits()
	if err := pruneReadyCacheWithLimits(cacheDir, neededBytes, protected, limits, time.Now()); err != nil {
		return err
	}
	freeBytes, err := availableDiskBytes(cacheDir)
	if err != nil {
		return err
	}
	needed := uint64(neededBytes)
	if needed > freeBytes || freeBytes-needed < limits.minFreeBytes {
		return errInsufficientDiskSpace
	}
	return nil
}
