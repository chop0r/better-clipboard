//go:build !windows

package main

import (
	"os"
	"path/filepath"
	"syscall"
)

func availableDiskBytes(dir string) (uint64, error) {
	target := existingParentDir(dir)
	var stat syscall.Statfs_t
	if err := syscall.Statfs(target, &stat); err != nil {
		return 0, err
	}
	return uint64(stat.Bavail) * uint64(stat.Bsize), nil
}

func existingParentDir(dir string) string {
	current := filepath.Clean(dir)
	for {
		if info, err := os.Stat(current); err == nil && info.IsDir() {
			return current
		}
		parent := filepath.Dir(current)
		if parent == current {
			return current
		}
		current = parent
	}
}
