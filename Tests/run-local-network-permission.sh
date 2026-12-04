#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/bc-network-permission.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc Sources/BetterClipboard/LocalNetworkPermission.swift Tests/LocalNetworkPermission/main.swift -o "$TEST_DIR/check"
"$TEST_DIR/check"
