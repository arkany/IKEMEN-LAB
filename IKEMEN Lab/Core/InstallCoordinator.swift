import Cocoa

/// Coordinates content installation from archives, folders, and fullgame packages.
/// Handles file dialogs, duplicate detection, progress reporting, and fullgame import.
final class InstallCoordinator {
    
    // MARK: - Properties
    
    /// Installs run one after another, so their questions don't pile up
    private let queue = DispatchQueue(label: "com.ikemenlab.install", qos: .userInitiated)
    
    /// The window to present dialogs in.
    weak var window: NSWindow?
    
    /// Called on status changes (message, color).
    var onStatusUpdate: ((String, NSColor) -> Void)?
    
    /// Called when content changes and views should refresh.
    var onContentChanged: (() -> Void)?
    
    // MARK: - Install Dialog
    
    /// Show the file open panel for installing content.
    func showInstallDialog() {
        guard let window = window else { return }
        
        let openPanel = NSOpenPanel()
        openPanel.title = "Install Content"
        openPanel.prompt = "Install"
        openPanel.message = "Select archives or folders containing characters, stages, screenpacks or lifebars."
        openPanel.allowsMultipleSelection = true
        openPanel.canChooseDirectories = true
        openPanel.canChooseFiles = true
        
        // Create accessory view with fullgame toggle
        let accessoryView = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 32))
        let fullgameToggle = NSButton(checkboxWithTitle: "Fullgame mode (import as collection)", target: nil, action: nil)
        fullgameToggle.state = AppSettings.shared.fullgameImportEnabled ? .on : .off
        fullgameToggle.toolTip = "Import entire MUGEN/IKEMEN packages as collections, including characters, stages, screenpack, fonts, and sounds."
        fullgameToggle.frame = NSRect(x: 10, y: 4, width: 280, height: 24)
        accessoryView.addSubview(fullgameToggle)
        openPanel.accessoryView = accessoryView
        
        openPanel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK else { return }
            
            // Update setting based on toggle state
            AppSettings.shared.fullgameImportEnabled = (fullgameToggle.state == .on)
            
            self?.handleDroppedFiles(openPanel.urls)
        }
    }
    
    // MARK: - Installing
    
    /// Install dropped files and folders, whatever they hold
    func handleDroppedFiles(_ urls: [URL]) {
        for url in urls {
            queue.async { [weak self] in
                self?.install(url, metadata: nil)
            }
        }
    }
    
    /// Install a file from the web and keep the details its page gave.
    /// Returns once it's done, so the caller can remove the file. Call it off the main thread.
    func installDownload(_ url: URL, metadata: InstallMetadata) {
        queue.sync { install(url, metadata: metadata) }
    }
    
    /// Runs on the install queue
    private func install(_ url: URL, metadata: InstallMetadata?) {
        guard let workingDir = IkemenBridge.shared.workingDirectory else {
            onMain { $0.showFailure("No IKEMEN GO folder", detail: "Choose your IKEMEN GO folder in Settings first.") }
            return
        }
        onMain { $0.onStatusUpdate?("Installing...", DesignColors.warning) }
        
        do {
            let source = try ContentInstaller.shared.openSource(url)
            defer { source.cleanUp() }
            
            if AppSettings.shared.fullgameImportEnabled,
               let manifest = FullgameImporter.shared.findFullgame(in: source.folder) {
                try installFullgame(manifest, to: workingDir)
            } else {
                try installContent(in: source.folder, to: workingDir, metadata: metadata)
            }
        } catch {
            onMain { $0.showFailure("Installation failed", detail: error.localizedDescription) }
        }
    }
    
    private func installContent(in folder: URL, to workingDir: URL, metadata: InstallMetadata?) throws {
        let report: InstallReport
        do {
            report = try ContentInstaller.shared.installFound(in: folder, to: workingDir, overwrite: false)
        } catch IkemenError.duplicateContent(let name) {
            guard ask(or: false, { $0.promptToOverwrite(name: name, completion: $1) }) else {
                onMain { $0.onStatusUpdate?("Cancelled", DesignColors.textTertiary) }
                return
            }
            report = try ContentInstaller.shared.installFound(in: folder, to: workingDir, overwrite: true)
        }
        if let metadata = metadata { store(metadata, for: report) }
        
        onMain { coordinator in
            coordinator.finish(status: report.title)
            if let problems = report.problems {
                ToastManager.shared.showInfo(title: "\(report.title), but check this", subtitle: problems, duration: 10)
            } else {
                ToastManager.shared.showSuccess(title: report.title, subtitle: "Added to your library.")
            }
        }
    }
    
    /// Web details describe one character, so skip them for packs
    private func store(_ metadata: InstallMetadata, for report: InstallReport) {
        let characters = report.items.filter { $0.kind == .character }
        guard characters.count == 1 else { return }
        do {
            try MetadataStore.shared.storeScrapedMetadata(ScrapedMetadata(
                characterId: characters[0].entry,
                name: metadata.name,
                author: metadata.author,
                version: metadata.version,
                description: metadata.description,
                tags: metadata.tags,
                sourceUrl: metadata.sourceUrl,
                scrapedAt: Date()
            ))
        } catch {
            print("Failed to store web details: \(error)")
        }
    }
    
    // MARK: - Fullgame Installation
    
    private func installFullgame(_ manifest: FullgameManifest, to workingDir: URL) throws {
        let result = try FullgameImporter.shared.installFullgame(manifest: manifest, to: workingDir) { [weak self] name, type in
            self?.ask(or: .skip) { $0.promptForDuplicateAction(name: name, type: type, completion: $1) } ?? .skip
        }
        
        onMain { coordinator in
            coordinator.finish(status: result.totalInstalled > 0 ? "Installed!" : "Nothing new to install")
            if result.totalInstalled > 0 {
                let title = result.collectionCreated.map { "Created \"\($0.name)\"" } ?? "Fullgame imported!"
                ToastManager.shared.showSuccess(title: title, subtitle: "Installed \(result.summary)")
            }
            if result.totalFailed > 0 {
                var failedItems = result.charactersFailed.map { "\($0.name) (character)" }
                failedItems += result.stagesFailed.map { "\($0.name) (stage)" }
                if let screenpackError = result.screenpackFailed {
                    failedItems.append("Screenpack: \(screenpackError)")
                }
                ToastManager.shared.showError(
                    title: "\(result.totalFailed) item(s) failed",
                    subtitle: failedItems.prefix(3).joined(separator: ", ")
                )
            }
        }
    }
    
    // MARK: - Main Thread
    
    private func onMain(_ action: @escaping (InstallCoordinator) -> Void) {
        DispatchQueue.main.async { [weak self] in
            if let self = self { action(self) }
        }
    }
    
    /// Show a question from the install queue and wait for the answer
    private func ask<Answer>(or fallback: Answer, _ prompt: @escaping (InstallCoordinator, @escaping (Answer) -> Void) -> Void) -> Answer {
        var answer = fallback
        let semaphore = DispatchSemaphore(value: 0)
        DispatchQueue.main.async { [weak self] in
            guard let self = self else {
                semaphore.signal()
                return
            }
            prompt(self) {
                answer = $0
                semaphore.signal()
            }
        }
        semaphore.wait()
        return answer
    }
    
    private func finish(status: String) {
        onStatusUpdate?(status, DesignColors.positive)
        IkemenBridge.shared.loadContent { [weak self] in
            self?.onContentChanged?()
        }
    }
    
    private func showFailure(_ title: String, detail: String) {
        onStatusUpdate?("Failed", DesignColors.redAccent)
        ToastManager.shared.showError(title: title, subtitle: detail)
    }
    
    // MARK: - Duplicate Prompts
    
    private func promptForDuplicateAction(name: String, type: String, completion: @escaping (DuplicateAction) -> Void) {
        guard let window = window else {
            completion(.skip)
            return
        }
        
        let alert = NSAlert()
        alert.messageText = "Duplicate \(type.capitalized)"
        alert.informativeText = "'\(name)' is already installed. What would you like to do?"
        alert.addButton(withTitle: "Overwrite")
        alert.addButton(withTitle: "Skip")
        alert.addButton(withTitle: "Overwrite All")
        alert.addButton(withTitle: "Skip All")
        alert.alertStyle = .warning
        
        alert.beginSheetModal(for: window) { response in
            switch response {
            case .alertFirstButtonReturn:
                completion(.overwrite)
            case .alertSecondButtonReturn:
                completion(.skip)
            case .alertThirdButtonReturn:
                completion(.overwriteAll)
            default:
                completion(.skipAll)
            }
        }
    }
    
    private func promptToOverwrite(name: String, completion: @escaping (Bool) -> Void) {
        guard let window = window else {
            completion(false)
            return
        }
        
        let alert = NSAlert()
        alert.messageText = "Duplicate Content"
        alert.informativeText = "'\(name)' is already installed. Do you want to overwrite it? The old version goes to the Trash."
        // Return shouldn't replace anything by accident
        alert.addButton(withTitle: "Overwrite").keyEquivalent = ""
        alert.addButton(withTitle: "Cancel")
        alert.alertStyle = .warning
        
        alert.beginSheetModal(for: window) { response in
            completion(response == .alertFirstButtonReturn)
        }
    }
}
