#!/bin/bash
# Optional component pinned to an official upstream release; no network at install time.
set -euo pipefail
cd "$(dirname "$0")/.."
VENDOR_VERSION=0.6.0
VENDOR_SHA=0b7ef26b337b59eb1aee689e4b2d18a815dc881f43056fb440b20015816122bb
VENDOR_FILE="dist/vendor/Better-Screenshot-$VENDOR_VERSION.dmg"
mkdir -p dist/vendor dist/components
if [[ ! -f "$VENDOR_FILE" ]]; then
  curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fL \
    "https://github.com/chop0r/better-screenshot/releases/download/v$VENDOR_VERSION/Better-Screenshot-$VENDOR_VERSION.dmg" \
    -o "$VENDOR_FILE.download"
  mv "$VENDOR_FILE.download" "$VENDOR_FILE"
fi
[[ "$(shasum -a 256 "$VENDOR_FILE" | awk '{print $1}')" == "$VENDOR_SHA" ]] || { echo 'Better Screenshot checksum mismatch' >&2; exit 1; }
MOUNT=$(mktemp -d "${TMPDIR:-/tmp}/bc-screenshot.XXXXXX")
cleanup() { hdiutil detach "$MOUNT" >/dev/null 2>&1 || true; rmdir "$MOUNT" 2>/dev/null || true; }
trap cleanup EXIT
hdiutil attach -readonly -nobrowse -mountpoint "$MOUNT" "$VENDOR_FILE" >/dev/null
VENDOR_APP="$MOUNT/Better Screenshot.app"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$VENDOR_APP/Contents/Info.plist")" == com.chopor.snappy ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$VENDOR_APP/Contents/Info.plist")" == "$VENDOR_VERSION" ]]
codesign --verify --deep --strict "$VENDOR_APP"
rm -rf dist/screenshot-root
mkdir -p dist/screenshot-root/Applications
cp -R "$VENDOR_APP" dist/screenshot-root/Applications/
pkgbuild --analyze --root dist/screenshot-root dist/screenshot-components.plist
/usr/libexec/PlistBuddy -c 'Add :0:BundleIsRelocatable bool false' dist/screenshot-components.plist
pkgbuild --root dist/screenshot-root --component-plist dist/screenshot-components.plist \
  --identifier com.chopor.betterscreenshot.installer --version "$VENDOR_VERSION" \
  --install-location / dist/components/Screenshot.pkg
rm -rf dist/screenshot-root dist/screenshot-components.plist
