package main

import (
	"crypto/sha256"
	"errors"
	"io"
	"os"
)

func sendFileTree(destination io.Writer, entries []sourceEntry) error {
	for _, entry := range entries {
		if !entry.Directory {
			if err := sendFileEntry(destination, entry); err != nil {
				return err
			}
		}
	}
	return nil
}

func sendFileEntry(destination io.Writer, entry sourceEntry) error {
	before, err := os.Lstat(entry.localPath)
	if err != nil {
		return err
	}
	if !before.Mode().IsRegular() || isFileReparsePoint(before) || before.Size() != entry.Size {
		return errors.New("source file changed since copy")
	}
	file, err := os.Open(entry.localPath)
	if err != nil {
		return err
	}
	defer file.Close()
	opened, err := file.Stat()
	if err != nil {
		return err
	}
	if !os.SameFile(before, opened) || opened.Size() != entry.Size {
		return errors.New("source file changed before opening")
	}
	hash := sha256.New()
	if _, err := io.CopyN(io.MultiWriter(destination, hash), file, entry.Size); err != nil {
		return err
	}
	after, err := file.Stat()
	if err != nil {
		return err
	}
	if after.Size() != opened.Size() || !after.ModTime().Equal(opened.ModTime()) {
		return errors.New("source file changed during transfer")
	}
	digest := hash.Sum(nil)
	n, err := destination.Write(digest)
	if err == nil && n != len(digest) {
		return io.ErrShortWrite
	}
	return err
}
