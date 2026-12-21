# Pi Web Desktop — Windows

WinForms + WebView2 wrapper around Pi Web (`http://127.0.0.1:30141/`).

## What it does

- Ensures the bundled Pi Web server is running: if `http://127.0.0.1:30141/` is not up, starts `payload\node\node.exe payload\app\node_modules\@agegr\pi-web\bin\pi-web.js --no-open` from the parent folder.
- Opens Pi Web in a native WebView2 window (persistent user data in `%LOCALAPPDATA%\PiWebDesktop\WebView2`).
- Single instance via the `Local\PiWebDesktopSingleInstance` mutex; a second launch signals the existing window to come to the front.
- F5 reload, F11 fullscreen, Esc exit fullscreen.
- External links open in the default browser; `127.0.0.1:30141` / `localhost:30141` links stay in the window.
- Polls `/api/agent/running` every 1.2 s. When a running session disappears, it notifies:
  - plays the custom chime `done.wav` (soft F5 → A5 → C6 bell/marimba arpeggio, 1.75 s stereo) through winmm `PlaySound`, so it follows the global system volume/mute; falls back to the Windows system notification sound (`SystemSounds.Asterisk`) if `done.wav` is missing;
  - 2.5 s cooldown so simultaneous completions produce one chime;
  - if the window is not foreground, flashes the window, sets unread count in the title `(n) Pi Web`, and marks the taskbar button (progress state);
  - mutes Pi Web's built-in Web Audio chime via `localStorage.setItem('pi-sound-enabled','false')` to avoid double sounds.
- Logs notification events to `notify.log` next to the executable.

## Build

```powershell
powershell -ExecutionPolicy Bypass -File .\build.ps1
```

Uses `%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe` (.NET Framework 4.x, C# 5 compatible) and the WebView2 SDK DLLs in `lib\`. Output goes to `dist\Pi Web Desktop.exe` with the WebView2 DLLs and `done.wav` copied alongside.

## Portable layout

`Pi Web Desktop.exe` expects the Pi Web payload in its own folder or its parent folder:

```text
Pi Web\
  desktop\
    Pi Web Desktop.exe
    done.wav
    Microsoft.Web.WebView2.Core.dll
    Microsoft.Web.WebView2.WinForms.dll
    WebView2Loader.dll
  payload\
    node\node.exe
    app\node_modules\@agegr\pi-web\bin\pi-web.js
```

The release zip already has this layout.
