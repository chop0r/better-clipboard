#!/bin/bash
# Runs with Command Line Tools alone; XCTest/full Xcode are not required.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/bc-lan-pipe.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc Sources/BetterClipboard/LanEventReader.swift Tests/LanPipe/main.swift -o "$TEST_DIR/check"
"$TEST_DIR/check"
