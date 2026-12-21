import Cocoa
import WebKit

let piWebPath = "/opt/homebrew/bin/pi-web"
let port = ProcessInfo.processInfo.environment["PORT"].flatMap { $0.isEmpty ? nil : $0 } ?? "30141"
let serverURL = URL(string: "http://127.0.0.1:\(port)/")!
let allowedHosts: Set<String> = ["127.0.0.1", "localhost", "::1"]
let home = FileManager.default.homeDirectoryForCurrentUser.path
let logDir = home + "/Library/Logs/Pi Web"
let serverLogPath = logDir + "/pi-web.log"
let dockLogPath = logDir + "/dock.log"
let pathPrefix = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

func logLine(_ text: String) {
    let formatter = ISO8601DateFormatter()
    let line = "[\(formatter.string(from: Date()))] \(text)\n"
    if let data = line.data(using: .utf8) {
        if FileManager.default.fileExists(atPath: dockLogPath),
           let fh = FileHandle(forWritingAtPath: dockLogPath) {
            fh.seekToEndOfFile()
            fh.write(data)
            try? fh.close()
        } else {
            try? FileManager.default.createDirectory(atPath: logDir, withIntermediateDirectories: true)
            try? data.write(to: URL(fileURLWithPath: dockLogPath))
        }
    }
}

func childEnvironment() -> [String: String] {
    var env = ProcessInfo.processInfo.environment
    if let existing = env["PATH"], !existing.isEmpty {
        env["PATH"] = pathPrefix + ":" + existing
    } else {
        env["PATH"] = pathPrefix
    }
    return env
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    var window: NSWindow!
    var webView: WKWebView!
    var serverProcess: Process?
    var pollTimer: Timer?
    var checking = false
    var downTicks = 0
    var wasUp = false
    var hasLoadedOnce = false
    var showingErrorPage = false
    var lastStartAttempt = Date.distantPast

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        logLine("app launched (pid \(ProcessInfo.processInfo.processIdentifier))")
        setupMenu()
        setupWindow()
        startPolling()
        checkServer { [weak self] up in
            guard let self else { return }
            if up {
                self.wasUp = true
                self.loadWeb()
            } else {
                self.startServer()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        logLine("app terminating")
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Closing Pi Web stops its local server as well.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: piWebPath)
        p.arguments = ["stop", "--port", port]
        p.environment = childEnvironment()
        do {
            try p.run()
            logLine("requested pi-web stop")
            let deadline = Date().addingTimeInterval(3)
            while p.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if p.isRunning {
                p.terminate()
                logLine("pi-web stop timed out; terminated")
            }
        } catch {
            logLine("failed to stop pi-web: \(error.localizedDescription)")
        }
        // Make sure a server we started ourselves is gone even if pi-web stop failed.
        if let sp = serverProcess, sp.isRunning {
            sp.terminate()
            logLine("terminated owned server process")
        }
        // Also close any leftover official Pi Web desktop app process.
        // Use LaunchServices bundle identity instead of pkill so we never match ourselves.
        for leftover in NSRunningApplication.runningApplications(withBundleIdentifier: "io.github.agegr.pi-web") {
            leftover.terminate()
            logLine("requested leftover official app termination (pid \(leftover.processIdentifier))")
        }
    }

    // MARK: - UI

    func setupWindow() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.preferences.isElementFullscreenEnabled = true
        webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = false

        let rect = NSRect(x: 0, y: 0, width: 1320, height: 860)
        window = NSWindow(contentRect: rect,
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered,
                          defer: false)
        window.title = "Pi Web"
        window.contentView = webView
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 640, height: 480)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        webView.loadHTMLString("""
        <html><body style="margin:0;background:#111;color:#ddd;font-family:-apple-system;display:flex;align-items:center;justify-content:center;height:100vh">
        <div style="font-size:15px;opacity:.8">Starting Pi Web…</div></body></html>
        """, baseURL: nil)
    }

    func showWindow() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func setupMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Pi Web", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Pi Web", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Pi Web", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        // Edit menu (clipboard shortcuts for WKWebView)
        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        // View menu
        let viewItem = NSMenuItem()
        mainMenu.addItem(viewItem)
        let viewMenu = NSMenu(title: "View")
        let reloadItem = NSMenuItem(title: "Reload", action: #selector(reloadAction), keyEquivalent: "r")
        reloadItem.target = self
        viewMenu.addItem(reloadItem)
        let browserItem = NSMenuItem(title: "Open in Browser", action: #selector(openInBrowserAction), keyEquivalent: "b")
        browserItem.keyEquivalentModifierMask = [.command, .shift]
        browserItem.target = self
        viewMenu.addItem(browserItem)
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        viewItem.submenu = viewMenu

        NSApp.mainMenu = mainMenu
    }

    @objc func reloadAction() {
        loadWeb()
    }

    @objc func openInBrowserAction() {
        NSWorkspace.shared.open(serverURL)
    }

    // MARK: - Web

    func loadWeb() {
        showingErrorPage = false
        hasLoadedOnce = true
        webView.load(URLRequest(url: serverURL))
    }

    func loadErrorPage() {
        showingErrorPage = true
        logLine("showing startup error page; is /opt/homebrew/bin/pi-web available?")
        let escapedLog = serverLogPath.replacingOccurrences(of: "\"", with: "&quot;")
        webView.loadHTMLString("""
        <html><body style="margin:0;background:#111;color:#ddd;font-family:-apple-system;display:flex;align-items:center;justify-content:center;height:100vh">
        <div style="max-width:640px;padding:24px;line-height:1.6">
        <div style="font-size:17px;margin-bottom:8px">Pi Web 未能启动</div>
        <div style="font-size:13px;opacity:.75">正在重试… 请确认 <code>/opt/homebrew/bin/pi-web</code> 可用；日志：<code>\(escapedLog)</code></div>
        </div></body></html>
        """, baseURL: nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        logLine("navigation failed: \(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        logLine("provisional navigation failed: \(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        if let scheme = url.scheme?.lowercased(), scheme == "about" || scheme == "data" || scheme == "blob" {
            decisionHandler(.allow)
            return
        }
        if let host = url.host, allowedHosts.contains(host) {
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
            return
        }
        // External link: open in the default browser.
        NSWorkspace.shared.open(url)
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if navigationResponse.isForMainFrame && !navigationResponse.canShowMIMEType {
            decisionHandler(.download)
        } else {
            decisionHandler(.allow)
        }
    }

    // MARK: - Downloads

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    private func uniqueDownloadURL(for filename: String) -> URL {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: home + "/Downloads")
        let safeName = filename.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        var candidate = downloads.appendingPathComponent(safeName.isEmpty ? "download" : safeName)
        let base = candidate.deletingPathExtension()
        let ext = candidate.pathExtension
        var counter = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(base.lastPathComponent)-\(counter)" : "\(base.lastPathComponent)-\(counter).\(ext)"
            candidate = base.deletingLastPathComponent().appendingPathComponent(name)
            counter += 1
        }
        return candidate
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let destination = uniqueDownloadURL(for: suggestedFilename)
        logLine("downloading to \(destination.path)")
        completionHandler(destination)
    }

    func downloadDidFinish(_ download: WKDownload) {
        logLine("download finished")
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        logLine("download failed: \(error.localizedDescription)")
    }

    // MARK: - WKUIDelegate (dialogs)

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "OK")
        if let window { alert.beginSheetModal(for: window) { _ in completionHandler() } } else { alert.runModal(); completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        if let window {
            alert.beginSheetModal(for: window) { response in completionHandler(response == .alertFirstButtonReturn) }
        } else {
            completionHandler(alert.runModal() == .alertFirstButtonReturn)
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let alert = NSAlert()
        alert.messageText = prompt
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        if let window {
            alert.beginSheetModal(for: window) { response in
                completionHandler(response == .alertFirstButtonReturn ? field.stringValue : nil)
            }
        } else {
            let response = alert.runModal()
            completionHandler(response == .alertFirstButtonReturn ? field.stringValue : nil)
        }
    }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        if allowedHosts.contains(origin.host) {
            decisionHandler(.grant)
        } else {
            decisionHandler(.prompt)
        }
    }

    // MARK: - Server management

    func startServer() {
        if let p = serverProcess, p.isRunning { return }
        let now = Date()
        if now.timeIntervalSince(lastStartAttempt) < 5 { return }
        lastStartAttempt = now
        try? FileManager.default.createDirectory(atPath: logDir, withIntermediateDirectories: true)
        if let attrs = try? FileManager.default.attributesOfItem(atPath: serverLogPath),
           let size = attrs[.size] as? NSNumber, size.intValue > 5 * 1024 * 1024 {
            try? FileManager.default.removeItem(atPath: serverLogPath)
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = [
            "-c",
            "exec \"$0\" --no-open --port \"$1\" >> \"$2\" 2>&1",
            piWebPath, port, serverLogPath
        ]
        p.environment = childEnvironment()
        do {
            try p.run()
            serverProcess = p
            logLine("started pi-web server process (pid \(p.processIdentifier))")
        } catch {
            logLine("failed to start pi-web: \(error.localizedDescription)")
        }
    }

    func checkServer(_ completion: @escaping (Bool) -> Void) {
        var request = URLRequest(url: serverURL)
        request.timeoutInterval = 1.5
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let task = URLSession.shared.dataTask(with: request) { _, response, _ in
            let up = (response as? HTTPURLResponse) != nil
            DispatchQueue.main.async { completion(up) }
        }
        task.resume()
    }

    func startPolling() {
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.poll()
        }
        if let pollTimer { RunLoop.main.add(pollTimer, forMode: .common) }
    }

    func poll() {
        if checking { return }
        checking = true
        checkServer { [weak self] up in
            guard let self else { return }
            self.checking = false
            if up {
                self.downTicks = 0
                if !self.wasUp {
                    self.wasUp = true
                    if self.hasLoadedOnce {
                        logLine("server back up; reloading")
                        self.webView.reload()
                    } else {
                        self.loadWeb()
                    }
                }
            } else {
                self.wasUp = false
                self.downTicks += 1
                if self.downTicks >= 2 {
                    self.startServer()
                }
                if !self.hasLoadedOnce && self.downTicks >= 8 && !self.showingErrorPage {
                    self.loadErrorPage()
                }
            }
        }
    }
}

// Single-instance guard: if launched a second time, focus the existing instance and exit.
let myPID = ProcessInfo.processInfo.processIdentifier
if let existing = NSRunningApplication.runningApplications(withBundleIdentifier: "local.piweb.dock").first(where: { $0.processIdentifier != myPID }) {
    existing.activate(options: [.activateAllWindows])
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
