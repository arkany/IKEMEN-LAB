import Cocoa

// MARK: - URL Scheme Payload Models

/// Payload structure from browser extension
struct InstallPayload: Codable {
    let downloadUrl: String?
    let fileData: String?  // Base64-encoded file data
    let fileName: String?
    let metadata: InstallMetadata
}

/// Metadata scraped from web page
struct InstallMetadata: Codable {
    let name: String?
    let author: String?
    let version: String?
    let description: String?
    let tags: [String]?
    let sourceUrl: String
    let scrapedAt: String  // ISO 8601 date string
}

// MARK: - AppDelegate

@main
class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    
    private var gameWindowController: GameWindowController?
    private var aboutWindowController: AboutWindowController?
    
    // MARK: - Application Lifecycle
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainWindow()
        
        // Check for updates in background (respects 24-hour interval)
        UpdateChecker.shared.checkOnLaunchIfNeeded()
    }
    
    func applicationWillTerminate(_ notification: Notification) {
        // Clean up emulator resources
        gameWindowController?.stopEmulation()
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
        guard let workingDir = IkemenBridge.shared.workingDirectory else {
            DispatchQueue.main.async { [weak self] in
                self?.showError("Working directory not set. Please configure IKEMEN GO path in Settings.")
            }
            return
        }
        
        do {
            // Install the content using ContentManager
            let result = try ContentManager.shared.installContent(from: fileURL, to: workingDir, overwrite: false)
            
            // Extract character ID from result
            let isCharacter = result.contains("character:")
            
            if isCharacter {
                // Get the most recently installed character from database
                // This is more reliable than trying to parse the folder name
                if let recentCharacters = try? MetadataStore.shared.allCharacters(),
                   let newestCharacter = recentCharacters.sorted(by: { $0.installedAt > $1.installedAt }).first {
                    
                    // Store scraped metadata linked to the actual character ID
                    let scrapedMetadata = ScrapedMetadata(
                        characterId: newestCharacter.id,
                        name: metadata.name,
                        author: metadata.author,
                        version: metadata.version,
                        description: metadata.description,
                        tags: metadata.tags,
                        sourceUrl: metadata.sourceUrl,
                        scrapedAt: Date()
                    )
                    
                    try? MetadataStore.shared.storeScrapedMetadata(scrapedMetadata)
                }
            }
            
            DispatchQueue.main.async { [weak self] in
                self?.showSuccess(result)
                // Post notification to refresh content views
                NotificationCenter.default.post(name: .contentChanged, object: nil)
            }
        } catch {
            DispatchQueue.main.async { [weak self] in
                self?.showError("Installation failed: \(error.localizedDescription)")
            }
        }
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
    
    /// Show success notification
    private func showSuccess(_ message: String) {
        let notification = NSUserNotification()
        notification.title = "IKEMEN Lab"
        notification.informativeText = message
        notification.soundName = NSUserNotificationDefaultSoundName
        NSUserNotificationCenter.default.deliver(notification)
    }
    
    // MARK: - Window Setup
    
    private func setupMainWindow() {
        gameWindowController = GameWindowController()
        gameWindowController?.showWindow(self)
        gameWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    
    // MARK: - Menu Actions
    
    @IBAction func openDocument(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip, .data]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Select a game file to play"
        panel.prompt = "Open"
        
        panel.begin { [weak self] response in
            if response == .OK, let url = panel.url {
                self?.gameWindowController?.loadGame(at: url)
            }
        }
    }
    
    @IBAction func togglePause(_ sender: Any?) {
        gameWindowController?.togglePause()
    }
    
    @IBAction func resetGame(_ sender: Any?) {
        gameWindowController?.resetGame()
    }
    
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
    
    // MARK: - Menu Validation
    
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let action = menuItem.action else { return true }
        
        switch action {
        case #selector(togglePause(_:)):
            let isPaused = gameWindowController?.isPaused ?? false
            menuItem.title = isPaused ? "Resume" : "Pause"
            return gameWindowController?.isGameLoaded ?? false
            
        case #selector(resetGame(_:)):
            return gameWindowController?.isGameLoaded ?? false
            
        default:
            return true
        }
    }
}
