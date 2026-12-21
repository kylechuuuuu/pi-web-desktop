# Pi Web Desktop — macOS

Native **Swift + AppKit + WKWebView** wrapper around Pi Web (`http://127.0.0.1:30141/`). It is a small `.app` with its own Dock icon and window — not Electron and not a Chrome app-mode launcher.

## Requirements

- macOS 13.0 or later
- Xcode Command Line Tools (`swiftc`)
- Pi Web CLI installed globally at `/opt/homebrew/bin/pi-web`:
  ```bash
  npm install -g @agegr/pi-web@latest
  ```
  (Tested with `@agegr/pi-web` 0.23.0, which runs on Node.js from Homebrew.)

## Features

- Opens Pi Web in a native `NSWindow` + `WKWebView`; the app owns its window, so clicking the Dock icon shows it and closing the window quits the app.
- Runs as a regular foreground app (`LSUIElement=false`) with the Pi Web icon, so its Dock icon shows the running indicator dot.
- Ensures the local pi-web server is running:
  - checks `http://127.0.0.1:30141/` every 2 s;
  - starts `/opt/homebrew/bin/pi-web --no-open --port 30141` if it is down;
  - restarts it automatically if it dies while the app is open, then reloads the page;
  - runs `pi-web stop --port 30141` with a 3 s timeout when the app quits (closing = closing);
  - shows a startup error page with the log path if the server cannot start, instead of hanging on "Starting Pi Web…".
- Single-instance guard: launching again focuses the existing window.
- Menu bar: Reload (⌘R), Open in Browser (⇧⌘B), full screen (⌃⌘F), standard clipboard shortcuts.
- Keeps `127.0.0.1` / `localhost` links inside the window; opens external links in the default browser.
- Handles JS `alert` / `confirm` / `prompt` sheets, media-capture permission for the local origin, and downloads (saved to `~/Downloads` with unique names).
- Logs to `~/Library/Logs/Pi Web/` (`pi-web.log` and `dock.log`); the server log is rotated/truncated above 5 MB.
- `install.sh` installs the app to `~/Applications/Pi Web.app` and registers `~/Library/LaunchAgents/local.piweb.dock.plist` so it starts at login.

## Build

```bash
./mac/build.sh
```

Output: `mac/dist/Pi Web.app`. The script compiles `src/main.swift`, copies `Info.plist` + `AppIcon.icns`, and ad-hoc signs the bundle.

## Install (optional convenience script)

```bash
./mac/install.sh
```

This builds the app, copies it to `~/Applications/Pi Web.app`, creates the LaunchAgent (`local.piweb.dock`, runs `/usr/bin/open -a` at login), bootstraps it, and opens the app.

To pin the icon in the Dock: right-click the running Pi Web icon → **Options → Keep in Dock**.

Uninstall:

```bash
./mac/uninstall.sh
```

## Layout

```text
mac/
  src/main.swift   # AppKit + WKWebView app, server lifecycle manager
  Info.plist       # App bundle metadata (bundle id local.piweb.dock, LSUIElement=false, ATS local exceptions)
  AppIcon.icns     # App / Dock icon
  build.sh         # Builds dist/Pi Web.app
  install.sh       # Install to ~/Applications + LaunchAgent + launch
  uninstall.sh     # Remove app + LaunchAgent
  README.md
```

## Notes

- Port defaults to `30141`; set `PORT` in the app environment to override it.
- Logs: `~/Library/Logs/Pi Web/pi-web.log` (server output) and `dock.log` (app events).
- The app targets `/opt/homebrew/bin/pi-web` (Apple Silicon Homebrew path). On Intel Homebrew installations adjust `piWebPath` in `src/main.swift` to `/usr/local/bin/pi-web`.
- The app is ad-hoc signed, which is fine for local builds. For distribution, sign with a Developer ID and notarize.
