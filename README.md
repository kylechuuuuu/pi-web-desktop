# Pi Web Desktop

A lightweight native desktop wrapper for [Pi Web](https://github.com/agegr/pi-web): WinForms + WebView2 on Windows, Swift + AppKit + WKWebView on macOS.

- **Windows**: available now (`windows/` + portable zip in Releases)
- **macOS**: available in source (`mac/`), native Swift + WKWebView wrapper

## Download (Windows)

Grab the latest `pi-web-desktop-windows-x64.zip` from [Releases](../../releases/latest), extract it, and run:

```text
desktop\Pi Web Desktop.exe
```

Requirements: Windows 10/11 x64 and the Microsoft Edge WebView2 Runtime (preinstalled on most Windows 11 systems).

The zip is a portable, ready-to-run package: it bundles the upstream Pi Web 0.23.0 payload (Node.js runtime + `@agegr/pi-web`) together with the desktop wrapper. No installer or global npm package needed.

## Features

- Native WebView2 window for Pi Web instead of a browser tab/PWA; starts the bundled Pi Web server on `127.0.0.1:30141` when it is not already running.
- Single instance; launching again focuses the existing window.
- F5 reloads, F11 toggles fullscreen, Esc leaves fullscreen.
- Opens external links in the default browser; keeps Pi Web links inside the window.
- Detects completed agent sessions via `/api/agent/running`, then plays a soft custom three-note chime (`done.wav`: F5 → A5 → C6 bell/marimba arpeggio, 1.75 s stereo) through the Windows audio pipeline, so it follows the global system volume/mute. Falls back to the Windows system notification sound if `done.wav` is missing. Includes a 2.5 s cooldown.
- Mutes Pi Web's built-in Web Audio chime (`localStorage pi-sound-enabled=false`) to avoid double sounds.
- Unread indicator: taskbar progress highlight + `(n) Pi Web` window title, and window flashing when a session finishes in the background. Clears when the window is activated.
- Completion events are logged to `notify.log` next to the executable.

## Repository layout

```text
windows/
  src/Program.cs       # WinForms + WebView2 wrapper
  src/app.manifest     # DPI awareness / Windows 10+ compatibility
  lib/                 # WebView2 SDK DLLs (Core, WinForms, Loader)
  pi-web.ico           # App icon
  done.wav             # Custom completion chime (F5 → A5 → C6)
  build.ps1            # Builds windows/dist/Pi Web Desktop.exe
  README.md
mac/                   # macOS version (native Swift + WKWebView wrapper)
```

The `payload/` folder (Node.js runtime and `@agegr/pi-web` files) is not stored in git; it is included in the Windows release zip.

## Build (macOS)

Requirements: macOS 13+, Xcode Command Line Tools (`swiftc`), and `@agegr/pi-web` installed globally (`npm install -g @agegr/pi-web@latest`, expected at `/opt/homebrew/bin/pi-web`).

```bash
./mac/build.sh     # builds mac/dist/Pi Web.app
./mac/install.sh   # optional: install to ~/Applications + login agent
```

See [`mac/README.md`](mac/README.md) for details.

## Build (Windows)

Requirements: Windows 10/11 x64, .NET Framework 4.8 (`csc.exe`).

```powershell
powershell -ExecutionPolicy Bypass -File .\windows\build.ps1
```

Output: `windows\dist\Pi Web Desktop.exe` plus the WebView2 DLLs. To use it, copy the `dist` contents into the `desktop` folder of a Pi Web installation (the parent folder must contain `payload\node\node.exe` and `payload\app\node_modules\@agegr\pi-web`).

## Credits

- [Pi Web](https://github.com/agegr/pi-web) and [pi](https://github.com/earendil-works/pi) by their respective authors.
- Built with Microsoft Edge WebView2.
- Desktop wrapper by [@kylechuuuuu](https://github.com/kylechuuuuu).
