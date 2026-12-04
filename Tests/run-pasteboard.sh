#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/bc-pasteboard.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc Sources/BetterClipboard/ClipboardReadQueue.swift -target "$(uname -m)-apple-macos15.0" Sources/BetterClipboard/Monitor.swift Sources/BetterClipboard/ClipStore.swift Sources/BetterClipboard/Settings.swift Sources/BetterClipboard/Strings.swift Sources/BetterClipboard/LanInvitation.swift Tests/Pasteboard/main.swift -o "$TEST_DIR/check"
BC_DATA_DIR="$TEST_DIR/history" "$TEST_DIR/check"
