#!/bin/bash
# Optional component pinned to an official upstream release; no network at install time.
set -euo pipefail
cd "$(dirname "$0")/.."
VENDOR_VERSION=0.6.1
VENDOR_RELEASE=0.6.1-beta.1
VENDOR_SHA=c2b5a23f329c0bef41bf1f1f9c97a3b5be9dc1dc39faccfc48753f7a5cf9128d
VENDOR_FILE="dist/vendor/Better-Screenshot-$VENDOR_RELEASE-macOS.dmg"
mkdir -p dist/vendor dist/components
if [[ ! -f "$VENDOR_FILE" ]]; then
  curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fL \
    "https://github.com/chop0r/better-screenshot/releases/download/v$VENDOR_RELEASE/Better-Screenshot-$VENDOR_RELEASE-macOS.dmg" \
    -o "$VENDOR_FILE.download"
  mv "$VENDOR_FILE.download" "$VENDOR_FILE"
fi
[[ "$(shasum -a 256 "$VENDOR_FILE" | awk '{print $1}')" == "$VENDOR_SHA" ]] || { echo 'Better Screenshot checksum mismatch' >&2; exit 1; }
WORK=$(mktemp -d "${TMPDIR:-/tmp}/bc-screenshot.XXXXXX")
MOUNT="$WORK/mount"
mkdir "$MOUNT"
cleanup() { hdiutil detach "$MOUNT" >/dev/null 2>&1 || true; rm -rf "$WORK"; }
trap cleanup EXIT
hdiutil attach -readonly -nobrowse -mountpoint "$MOUNT" "$VENDOR_FILE" >/dev/null
pkgutil --expand-full "$MOUNT/Install Better Screenshot.app/Contents/Resources/Install.pkg" "$WORK/payload"
VENDOR_APP="$WORK/payload/Payload/Applications/Better Screenshot.app"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$VENDOR_APP/Contents/Info.plist")" == com.chopor.snappy ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$VENDOR_APP/Contents/Info.plist")" == "$VENDOR_VERSION" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :BCReleaseVersion' "$VENDOR_APP/Contents/Info.plist")" == "$VENDOR_RELEASE" ]]
codesign --verify --deep --strict "$VENDOR_APP"
VENDOR_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$VENDOR_APP/Contents/Info.plist")"
printf '%s' "$VENDOR_BUILD" > dist/screenshot-package-version.txt
rm -rf dist/screenshot-root
mkdir -p dist/screenshot-root/Applications
cp -R "$VENDOR_APP" dist/screenshot-root/Applications/
pkgbuild --analyze --root dist/screenshot-root dist/screenshot-components.plist
/usr/libexec/PlistBuddy -c 'Add :0:BundleIsRelocatable bool false' dist/screenshot-components.plist
pkgbuild --root dist/screenshot-root --component-plist dist/screenshot-components.plist \
  --identifier com.chopor.betterscreenshot.installer --version "$VENDOR_BUILD" \
  --install-location / dist/components/Screenshot.pkg
rm -rf dist/screenshot-root dist/screenshot-components.plist
