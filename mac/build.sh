#!/usr/bin/env bash
# Build Pi Web.app (native macOS WKWebView wrapper) into mac/dist/.
set -euo pipefail

MAC_DIR="$(cd "$(dirname "$0")" && pwd)"
DIST_DIR="$MAC_DIR/dist"
APP="$DIST_DIR/Pi Web.app"

echo "==> Compiling PiWebDock (Swift + AppKit + WebKit)"
rm -rf "$DIST_DIR"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -swift-version 5 "$MAC_DIR/src/main.swift" \
  -framework Cocoa -framework WebKit \
  -o "$APP/Contents/MacOS/PiWebDock"

cp "$MAC_DIR/Info.plist" "$APP/Contents/Info.plist"
cp "$MAC_DIR/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

plutil -lint "$APP/Contents/Info.plist" >/dev/null
codesign --force --deep --sign - "$APP" >/dev/null

echo "==> Built: $APP"
