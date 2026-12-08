package main

import (
	"bytes"
	"os"
	"path/filepath"
	"reflect"
	"testing"
)

func TestCollectFileSources(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "Папка")
	if err := os.MkdirAll(filepath.Join(dir, "empty"), 0700); err != nil {
		t.Fatal(err)
	}
	file := filepath.Join(dir, "test.txt")
	if err := os.WriteFile(file, []byte("hello"), 0600); err != nil {
		t.Fatal(err)
	}
	sources, total, err := collectFileSources([]string{dir})
	if err != nil {
		t.Fatal(err)
	}
	var manifest []fileEntry
	for _, source := range sources {
		manifest = append(manifest, source.fileEntry)
	}
	want := []fileEntry{
		{Path: "Папка", Directory: true},
		{Path: "Папка/empty", Directory: true},
		{Path: "Папка/test.txt", Size: 5},
	}
	if !reflect.DeepEqual(manifest, want) || total != 5 || sources[2].localPath != file {
		t.Fatalf("unexpected manifest: %#v; %d bytes", manifest, total)
	}
	if verified, err := validateFileManifest(manifest); err != nil || verified != total {
		t.Fatalf("manifest validation: size %d, error %v", verified, err)
	}
	var stream bytes.Buffer
	if err := sendFileTree(&stream, sources); err != nil {
		t.Fatal(err)
	}
	payload := stream.Bytes()
	cache := t.TempDir()
	for _, broken := range [][]byte{payload[:2], make([]byte, len(payload))} {
		if _, err := receiveFileTree(cache, manifest, bytes.NewReader(broken)); err == nil {
			t.Fatal("broken stream accepted")
		}
		if entries, err := os.ReadDir(cache); err != nil || len(entries) != 0 {
			t.Fatalf("failed transfer left files: %v, %v", entries, err)
		}
	}
	result, err := receiveFileTree(cache, manifest, bytes.NewReader(payload))
	if err != nil {
		t.Fatal(err)
	}
	if data, err := os.ReadFile(filepath.Join(result, "Папка", "test.txt")); err != nil || string(data) != "hello" {
		t.Fatalf("unexpected received contents: %q, %v", data, err)
	}
	if info, err := os.Stat(filepath.Join(result, "Папка", "empty")); err != nil || !info.IsDir() {
		t.Fatalf("empty directory missing: %v", err)
	}
	if _, err := os.MkdirTemp(cache, pendingTransferPrefix); err != nil {
		t.Fatal(err)
	}
	if err := cleanPartialTransfers(cache); err != nil {
		t.Fatal(err)
	}
	if entries, err := os.ReadDir(cache); err != nil || len(entries) != 1 || entries[0].Name() != filepath.Base(filepath.Dir(result)) {
		t.Fatalf("startup cleanup removed unexpected contents: %v, %v", entries, err)
	}
}

func TestManifestRejectsUnsafeEntries(t *testing.T) {
	for _, path := range []string{"../test", "/test", "C:/test", "test\\file",
		"test:stream", "NUL.txt", "com¹", "test.", "test ", "missing/parent"} {
		t.Run(path, func(t *testing.T) {
			if _, err := validateFileManifest([]fileEntry{{Path: path}}); err == nil {
				t.Fatal("invalid path accepted")
			}
		})
	}
	if _, err := validateFileManifest([]fileEntry{{Path: "Example"}, {Path: "example"}}); err == nil {
		t.Fatal("duplicate case-insensitive name accepted")
	}
}
