#!/usr/bin/env bash
# Build, install to ~/Applications, register the login agent, and launch Pi Web.
set -euo pipefail

MAC_DIR="$(cd "$(dirname "$0")" && pwd)"
"$MAC_DIR/build.sh"

APP_SRC="$MAC_DIR/dist/Pi Web.app"
APP_DEST_DIR="$HOME/Applications"
APP_DEST="$APP_DEST_DIR/Pi Web.app"
AGENT_DIR="$HOME/Library/LaunchAgents"
AGENT_PLIST="$AGENT_DIR/local.piweb.dock.plist"

if ! command -v /opt/homebrew/bin/pi-web >/dev/null 2>&1 && [ ! -x /opt/homebrew/bin/pi-web ]; then
  echo "warning: /opt/homebrew/bin/pi-web not found." >&2
  echo "         Install it with: npm install -g @agegr/pi-web@latest" >&2
fi

mkdir -p "$APP_DEST_DIR" "$AGENT_DIR"
pkill -x PiWebDock 2>/dev/null || true
sleep 1
rm -rf "$APP_DEST"
cp -R "$APP_SRC" "$APP_DEST"

cat > "$AGENT_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>local.piweb.dock</string>
	<key>ProgramArguments</key>
	<array>
		<string>/usr/bin/open</string>
		<string>-a</string>
		<string>$APP_DEST</string>
	</array>
	<key>RunAtLoad</key>
	<true/>
	<key>ProcessType</key>
	<string>Interactive</string>
</dict>
</plist>
PLIST

launchctl bootout "gui/$(id -u)" "$AGENT_PLIST" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$AGENT_PLIST"
open "$APP_DEST"

echo "==> Installed: $APP_DEST"
echo "==> Login agent: $AGENT_PLIST"
echo "==> Tip: right-click the Dock icon > Options > Keep in Dock to pin it."
