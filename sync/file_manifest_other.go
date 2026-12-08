//go:build !windows

package main

import "io/fs"

func isFileReparsePoint(fs.FileInfo) bool { return false }
