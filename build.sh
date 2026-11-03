#!/bin/bash
# Builds BetterClipboard.app (menu-bar app, no Dock icon) next to this script.
set -e
cd "$(dirname "$0")"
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
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
PL
codesign --force --sign - "$APP"
echo "Готово: $(pwd)/$APP"
