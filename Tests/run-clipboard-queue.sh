#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/bc-queue.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc Sources/BetterClipboard/ClipboardReadQueue.swift Tests/ClipboardReadQueue/main.swift -o "$TEST_DIR/queue"
"$TEST_DIR/queue"
swiftc Sources/BetterClipboard/LanInvitation.swift Tests/LanInvitation/main.swift -o "$TEST_DIR/invitation"
"$TEST_DIR/invitation"
