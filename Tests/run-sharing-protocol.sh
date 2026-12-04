#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/bc-sharing.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc Sources/BetterClipboard/SharingProtocol.swift Tests/SharingProtocol/main.swift -o "$TEST_DIR/check"
"$TEST_DIR/check"
