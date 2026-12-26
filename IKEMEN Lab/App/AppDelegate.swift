import Cocoa

// MARK: - AppDelegate

@main
class AppDelegate: NSObject, NSApplicationDelegate {
    
    private var gameWindowController: GameWindowController?
    private var aboutWindowController: AboutWindowController?
    
    // MARK: - Application Lifecycle
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainWindow()
        
        // Check for updates in background (respects 24-hour interval)
        UpdateChecker.shared.checkOnLaunchIfNeeded()
    }
    
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }
    
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        return true
    }
    
    // MARK: - URL Scheme Handling
    
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            handleURLScheme(url)
        }
    }
    
    /// Handle ikemenlab:// URL scheme from browser extension
    private func handleURLScheme(_ url: URL) {
        guard url.scheme == "ikemenlab" else { return }
        
        // Parse URL: ikemenlab://install?data={payload}
        if url.host == "install" {
            handleInstallRequest(from: url)
        }
    }
    
    /// Handle installation request from browser extension.
    /// Any website can open this link, so nothing happens until the person agrees.
    private func handleInstallRequest(from url: URL) {
        let request: WebInstallRequest
        do {
            request = try WebInstallRequest(url: url)
        } catch {
            showError(error.localizedDescription)
            return
        }
        
        guard confirmInstall(request) else { return }
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            switch request.source {
            case .file(let data):
                self?.installFromData(data, request: request)
            case .download(let downloadURL):
                self?.downloadAndInstall(from: downloadURL, request: request)
            }
        }
    }
    
    private func confirmInstall(_ request: WebInstallRequest) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = request.confirmationTitle
        alert.informativeText = request.confirmationDetail
        alert.addButton(withTitle: "Install")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
    
    /// Install content from data (base64 decoded from extension)
    private func installFromData(_ data: Data, request: WebInstallRequest) {
        do {
            let folder = try WebInstallRequest.makeDownloadFolder()
            defer { try? FileManager.default.removeItem(at: folder) }
            
            let destFile = folder.appendingPathComponent(request.fileName)
            try data.write(to: destFile)
            installDownloadedContent(at: destFile, metadata: request.metadata)
        } catch {
            DispatchQueue.main.async { [weak self] in
                self?.showError("Failed to save file: \(error.localizedDescription)")
            }
        }
    }
    
    /// Download content from URL and install it
    private func downloadAndInstall(from downloadURL: URL, request: WebInstallRequest) {
        // Show notification that download is starting
        DispatchQueue.main.async {
            let notification = NSUserNotification()
            notification.title = "IKEMEN Lab"
            notification.informativeText = "Downloading \(request.metadata.name ?? "content")..."
            NSUserNotificationCenter.default.deliver(notification)
        }
        
        let task = URLSession.shared.downloadTask(with: downloadURL) { [weak self] tempLocation, response, error in
            guard let self = self else { return }
            
            guard let tempLocation = tempLocation else {
                let reason = error?.localizedDescription ?? "No data received"
                DispatchQueue.main.async {
                    self.showError("Download failed: \(reason)")
                }
                return
            }
            
            do {
                let folder = try WebInstallRequest.makeDownloadFolder()
                defer { try? FileManager.default.removeItem(at: folder) }
                
                let destFile = folder.appendingPathComponent(self.downloadFileName(for: response, request: request))
                try FileManager.default.moveItem(at: tempLocation, to: destFile)
                
                // Sites send a login or error page instead of the file when signed out
                guard ContentInstaller.shared.isArchive(destFile) else {
                    DispatchQueue.main.async {
                        self.showError("Download requires login. Please download the file manually from \(downloadURL.host ?? "the site"), then drag it into IKEMEN Lab.")
                    }
                    return
                }
                
                self.installDownloadedContent(at: destFile, metadata: request.metadata)
            } catch {
                DispatchQueue.main.async {
                    self.showError("Failed to save download: \(error.localizedDescription)")
                }
            }
        }
        task.resume()
    }
    
    private func downloadFileName(for response: URLResponse?, request: WebInstallRequest) -> String {
        if let header = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition"),
           let name = WebInstallRequest.fileName(fromContentDisposition: header) {
            return WebInstallRequest.safeFileName(name)
        }
        if let name = response?.suggestedFilename, !name.hasSuffix(".php"), !name.hasSuffix(".html") {
            return WebInstallRequest.safeFileName(name)
        }
        return WebInstallRequest.safeFileName(request.metadata.name.map { "\($0).zip" })
    }
    
    /// Install downloaded content and store scraped metadata
    private func installDownloadedContent(at fileURL: URL, metadata: InstallMetadata) {
        gameWindowController?.installDownload(fileURL, metadata: metadata)
    }
    
    /// Show error alert
    private func showError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Installation Error"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
    
    // MARK: - Window Setup
    
    private func setupMainWindow() {
        gameWindowController = GameWindowController()
        gameWindowController?.showWindow(self)
        gameWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    
    // MARK: - Menu Actions
    
    @IBAction func toggleFullScreen(_ sender: Any?) {
        gameWindowController?.window?.toggleFullScreen(sender)
    }
    
    @IBAction func showSettings(_ sender: Any?) {
        // Select the Settings nav item in the main window
        gameWindowController?.selectSettingsNavItem()
    }
    
    @IBAction func checkForUpdates(_ sender: Any?) {
        UpdateChecker.shared.checkForUpdatesInteractively()
    }
    
    @IBAction func showAboutWindow(_ sender: Any?) {
        if aboutWindowController == nil {
            aboutWindowController = AboutWindowController()
        }
        aboutWindowController?.showAboutWindow()
    }
}
