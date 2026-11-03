#!/bin/bash
# Builds a universal (Apple Silicon + Intel) Better Clipboard.app and wraps it into a .dmg installer.
set -e
cd "$(dirname "$0")"
VERSION="${1:-0.1.0}"
swift build -c release --arch arm64 --arch x86_64
APP="Better Clipboard.app"
rm -rf "$APP" dist
mkdir -p "$APP/Contents/MacOS" dist/stage
cp "$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/BetterClipboard" "$APP/Contents/MacOS/BetterClipboard"
mkdir -p "$APP/Contents/Resources"; cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Better Clipboard</string>
<key>CFBundleDisplayName</key><string>Better Clipboard</string>
<key>CFBundleExecutable</key><string>BetterClipboard</string>
<key>CFBundleIdentifier</key><string>com.chopor.betterclipboard</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
PL
codesign --force --sign - "$APP"
cp -R "$APP" dist/stage/
ln -s /Applications dist/stage/Applications
hdiutil create -volname "Better Clipboard" -srcfolder dist/stage -ov -format UDZO "dist/Better-Clipboard-$VERSION.dmg"
rm -rf dist/stage
echo "Готово: $(pwd)/dist/Better-Clipboard-$VERSION.dmg"
