package main

import (
	"errors"
	"os"
	"path/filepath"
)

func acquireState(dir string) (*os.File, error) {
	if e := os.MkdirAll(dir, 0700); e != nil {
		return nil, e
	}
	path := filepath.Join(dir, "service.lock")
	if info, e := os.Lstat(path); e == nil && !info.Mode().IsRegular() {
		return nil, errors.New("invalid device state lock")
	}
	file, e := os.OpenFile(path, os.O_CREATE|os.O_RDWR, 0600)
	if e != nil {
		return nil, e
	}
	if e = lockState(file); e != nil {
		file.Close()
		return nil, errors.New("device state is already in use")
	}
	return file, nil
}
