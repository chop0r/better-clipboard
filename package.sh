#!/bin/bash
# Builds a universal app and a standard macOS Installer package inside a DMG.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="${1:-$(cat VERSION)}"
source ./tools/macos-version.sh "$VERSION"
command -v go >/dev/null || { echo "Go is needed to build BetterClipboardLink." >&2; exit 1; }
swift build -c release --arch arm64 --arch x86_64
APP="Better Clipboard.app"
rm -rf "$APP" dist/stage
mkdir -p "$APP/Contents/MacOS" dist/stage dist/components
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
(cd sync && CGO_ENABLED=0 GOARCH=arm64 go build -trimpath -o ../dist/Link-arm64 .)
(cd sync && CGO_ENABLED=0 GOARCH=amd64 go build -trimpath -o ../dist/Link-amd64 .)
lipo -create dist/Link-arm64 dist/Link-amd64 -output "$APP/Contents/MacOS/BetterClipboardLink"
codesign --force --sign - "$APP/Contents/MacOS/BetterClipboardLink"
codesign --force --sign - "$APP"
rm -rf dist/pkg-root
mkdir -p dist/pkg-root/Applications
cp -R "$APP" dist/pkg-root/Applications/
pkgbuild --analyze --root dist/pkg-root dist/components.plist
/usr/libexec/PlistBuddy -c 'Add :0:BundleIsRelocatable bool false' dist/components.plist
pkgbuild --root dist/pkg-root --component-plist dist/components.plist \
  --identifier com.chopor.betterclipboard.installer --version "$BUILD_VERSION" \
  --install-location / dist/components/Clipboard.pkg
./tools/package-macos-screenshot.sh
SCREENSHOT_PACKAGE_VERSION="$(cat dist/screenshot-package-version.txt)"
cat > dist/distribution.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
  <title>Better Clipboard $VERSION</title>
  <options customize="always" require-scripts="false" hostArchitectures="arm64,x86_64"/>
  <domains enable_anywhere="false" enable_currentUserHome="false" enable_localSystem="true"/>
  <volume-check script="true"><allowed-os-versions><os-version min="15.0"/></allowed-os-versions></volume-check>
  <choices-outline><line choice="clipboard"/><line choice="screenshot"/></choices-outline>
  <choice id="clipboard" title="Better Clipboard $VERSION" selected="true" enabled="false">
    <pkg-ref id="com.chopor.betterclipboard.installer"/>
  </choice>
  <choice id="screenshot" title="Установить Better Screenshot" start_selected="false"
    description="Better Screenshot 0.6.1-beta.1 — редактор снимков. Необязательный компонент. Если приложение уже установлено, оставьте галочку выключенной. / Optional screenshot editor; leave unchecked if already installed.">
    <pkg-ref id="com.chopor.betterscreenshot.installer"/>
  </choice>
  <pkg-ref id="com.chopor.betterclipboard.installer" version="$BUILD_VERSION">Clipboard.pkg</pkg-ref>
  <pkg-ref id="com.chopor.betterscreenshot.installer" version="$SCREENSHOT_PACKAGE_VERSION">Screenshot.pkg</pkg-ref>
</installer-gui-script>
XML
productbuild --distribution dist/distribution.xml --package-path dist/components \
  "dist/Better-Clipboard-$VERSION.pkg"
./tools/build-installer-app.sh "dist/Better-Clipboard-$VERSION.pkg" "Better Clipboard" \
  com.chopor.betterclipboard "$VERSION" true Resources/AppIcon.icns "dist/stage/Install Better Clipboard.app"
cp docs/licenses/BetterScreenshot-MIT.txt dist/stage/BetterScreenshot-LICENSE.txt
cat > dist/stage/INSTALL.txt <<TXT
Better Clipboard $VERSION
Open Install Better Clipboard.app to install in /Applications.
The standard macOS Installer handles installation and updates.
Optionally select Install Better Screenshot. It is unchecked by default.
Better Screenshot 0.6.1-beta.1 is bundled from its official release; no install-time downloads.
History, preferences and paired-device keys stay in your user Library.
After success, choose Launch Better Clipboard and click Finish, or leave it unchecked.
This beta is ad-hoc signed; the installer is not Developer ID signed/notarized.
Uninstall: quit the app, remove it from Login Items, and move it to Trash.
TXT
hdiutil create -volname "Better Clipboard" -srcfolder dist/stage -ov -format UDZO "dist/Better-Clipboard-$VERSION.dmg"
rm -rf dist/stage dist/pkg-root dist/components.plist
echo "Готово: $(pwd)/dist/Better-Clipboard-$VERSION.dmg"
