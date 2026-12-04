#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
PKG="$1"; APP_NAME="$2"; APP_ID="$3"; RELEASE="$4"; OFFER_SCREENSHOT="$5"; ICON="$6"; OUTPUT="$7"
mkdir -p "$OUTPUT/Contents/MacOS" "$OUTPUT/Contents/Resources"
swiftc -module-cache-path "${CLANG_MODULE_CACHE_PATH:-$PWD/dist/installer-cache}" -O -target arm64-apple-macos15.0 tools/InstallerApp.swift -o dist/Installer-arm64
swiftc -module-cache-path "${CLANG_MODULE_CACHE_PATH:-$PWD/dist/installer-cache}" -O -target x86_64-apple-macos15.0 tools/InstallerApp.swift -o dist/Installer-x86_64
lipo -create dist/Installer-arm64 dist/Installer-x86_64 -output "$OUTPUT/Contents/MacOS/InstallBetterApp"
cp "$PKG" "$OUTPUT/Contents/Resources/Install.pkg"
cp "$ICON" "$OUTPUT/Contents/Resources/AppIcon.icns"
PLIST="$OUTPUT/Contents/Info.plist"
plutil -create xml1 "$PLIST"
plutil -insert CFBundleIdentifier -string "$APP_ID.setup" "$PLIST"
plutil -insert CFBundleName -string "Install $APP_NAME" "$PLIST"
plutil -insert CFBundleExecutable -string InstallBetterApp "$PLIST"
plutil -insert CFBundlePackageType -string APPL "$PLIST"
plutil -insert CFBundleIconFile -string AppIcon "$PLIST"
plutil -insert CFBundleVersion -string 1 "$PLIST"
plutil -insert LSMinimumSystemVersion -string 15.0 "$PLIST"
plutil -insert TargetApplicationName -string "$APP_NAME" "$PLIST"
plutil -insert TargetBundleIdentifier -string "$APP_ID" "$PLIST"
plutil -insert ReleaseVersion -string "$RELEASE" "$PLIST"
plutil -insert OfferScreenshot -bool "$OFFER_SCREENSHOT" "$PLIST"
codesign --force --sign - "$OUTPUT"
