#!/bin/bash
#claude
# Aufruf: ./build.sh          baut nur
#         ./build.sh install  baut und installiert nach /Applications
# Baut "build/Claude Nutzung.app". Braucht nur die Xcode Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Claude Nutzung.app"
mkdir -p "$APP/Contents/MacOS"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Claude Nutzung</string>
  <key>CFBundleIdentifier</key><string>local.claude-nutzung</string>
  <key>CFBundleExecutable</key><string>ClaudeNutzung</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleDevelopmentRegion</key><string>de</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>1.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST

mkdir -p "$APP/Contents/Resources"
if [ ! -f build/AppIcon.icns ] || [ Tools/icon.swift -nt build/AppIcon.icns ]; then
  swift Tools/icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

swiftc -O -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macosx14.0" \
  Sources/*.swift -o "$APP/Contents/MacOS/ClaudeNutzung"
codesign --force --sign - "$APP"
echo "Fertig: $PWD/$APP"

if [ "${1:-}" = "install" ]; then
  TARGET="/Applications/Claude Nutzung.app"
  pkill -x ClaudeNutzung || true
  sleep 1
  rm -rf "$TARGET"
  ditto "$APP" "$TARGET"
  open "$TARGET"
  echo "Installiert: $TARGET"
fi
