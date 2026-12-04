#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/bc-promised.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc Tests/PromisedClipboardOwner/main.swift -o "$TEST_DIR/owner"
swiftc Sources/BetterClipboard/ClipboardReadQueue.swift Tests/PromisedClipboard/main.swift -o "$TEST_DIR/check"
"$TEST_DIR/check" "$TEST_DIR/owner"
