#!/usr/bin/env bash
# Remove the installed app and its login agent. (Pi Web server data is untouched.)
set -euo pipefail

APP="$HOME/Applications/Pi Web.app"
AGENT_PLIST="$HOME/Library/LaunchAgents/local.piweb.dock.plist"

launchctl bootout "gui/$(id -u)" "$AGENT_PLIST" 2>/dev/null || true
rm -f "$AGENT_PLIST"
pkill -x PiWebDock 2>/dev/null || true
sleep 1
rm -rf "$APP"

echo "==> Removed Pi Web.app and login agent"
