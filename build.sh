#!/bin/bash
# Builds BetterClipboard.app (menu-bar app, no Dock icon) next to this script.
set -e
cd "$(dirname "$0")"
VERSION="$(cat VERSION)"
source ./tools/macos-version.sh "$VERSION"
command -v go >/dev/null || { echo "Go is needed to build BetterClipboardLink." >&2; exit 1; }
swift build -c release
APP="Better Clipboard.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/BetterClipboard "$APP/Contents/MacOS/BetterClipboard"
mkdir -p "$APP/Contents/Resources"; cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Better Clipboard</string><key>CFBundleDisplayName</key><string>Better Clipboard</string>
<key>CFBundleExecutable</key><string>BetterClipboard</string>
<key>CFBundleIdentifier</key><string>com.chopor.betterclipboard</string>
<key>CFBundleVersion</key><string>$BUILD_VERSION</string>
<key>CFBundleShortVersionString</key><string>$BUNDLE_VERSION</string>
<key>BCReleaseVersion</key><string>$VERSION</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSBonjourServices</key><array><string>_betterclipboard._tcp</string></array>
<key>NSLocalNetworkUsageDescription</key><string>Connect to another Better Clipboard device on your local network.</string>
<key>LSUIElement</key><true/>
</dict></plist>
PL
(cd sync && CGO_ENABLED=0 go build -trimpath -o "../$APP/Contents/MacOS/BetterClipboardLink" .)
codesign --force --sign - "$APP/Contents/MacOS/BetterClipboardLink"
codesign --force --sign - "$APP"
echo "Готово: $(pwd)/$APP"
