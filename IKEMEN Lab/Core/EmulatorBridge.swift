import Foundation
import Combine
import AppKit

// MARK: - Models (see Models/ folder)
// CharacterInfo -> Models/CharacterInfo.swift
// StageInfo -> Models/StageInfo.swift
// SFF parsing -> Core/SFFParser.swift

// MARK: - Engine State

/// Current state of the Ikemen GO engine
enum EngineState {
    case idle
    case launching
    case running
    case terminated(Int32)  // Exit code
    case error(Error)
}

// MARK: - Ikemen Bridge

/// Bridge between Swift app and Ikemen GO engine
class IkemenBridge: ObservableObject {
    
    // MARK: - Singleton
    
    static let shared = IkemenBridge()
    
    // MARK: - Published State
    
    @Published private(set) var engineState: EngineState = .idle
    @Published private(set) var characters: [CharacterInfo] = []
    @Published private(set) var stages: [StageInfo] = []
    @Published private(set) var screenpacks: [ScreenpackInfo] = []
    /// Every set of lifebars in the game folder. The active one is what the active screenpack shows.
    @Published private(set) var lifebars: [ScreenpackInfo] = []
    
    // MARK: - Process
    
    /// The game, when it runs as a bare binary rather than an app
    private var ikemenProcess: Process?
    
    // MARK: - Paths
    
    /// The game: an app bundle or a bare binary
    private var enginePath: URL?
    private var engineWorkingDirectory: URL?
    
    /// Public accessor for the Ikemen GO working directory
    public var workingDirectory: URL? {
        return engineWorkingDirectory
    }
    
    /// Set the working directory (used by FRE when user selects IKEMEN GO location)
    public func setWorkingDirectory(_ url: URL) {
        engineWorkingDirectory = url
        enginePath = Self.findEngine(in: url)
        print("Engine: \(enginePath?.path ?? "not found in \(url.path)")")
        do {
            try MetadataStore.shared.initialize(workingDir: url)
        } catch {
            print("Failed to initialize MetadataStore: \(error)")
        }
    }
    
    private static func findEngine(in folder: URL) -> URL? {
        #if arch(arm64)
        let binaries = ["Ikemen_GO_MacOSARM", "Ikemen_GO_MacOS"]
        #else
        let binaries = ["Ikemen_GO_MacOS"]
        #endif
        return (["I.K.E.M.E.N-Go.app"] + binaries)
            .map { folder.appendingPathComponent($0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }
    
    // For tracking the launched app
    private var launchedAppPID: pid_t?
    private var terminationObserver: NSObjectProtocol?
    
    // MARK: - Initialization
    
    private init() {
        findEngine()
        setupTerminationObserver()
        setupCollectionObserver()
        detectRunningGame()
        loadContent()
    }
    
    deinit {
        if let observer = terminationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        NotificationCenter.default.removeObserver(self, name: .collectionActivated, object: nil)
    }
    
    // MARK: - Termination Observer
    
    private func setupTerminationObserver() {
        terminationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            self?.handleAppTermination(notification)
        }
    }
    
    private func handleAppTermination(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
            return
        }
        
        // Check if this is the Ikemen GO app we launched
        if let launchedPID = launchedAppPID, app.processIdentifier == launchedPID {
            print("Ikemen GO terminated (PID: \(launchedPID))")
            launchedAppPID = nil
            engineState = .idle
            NotificationCenter.default.post(name: .gameStatusChanged, object: nil)
        } else if let executableURL = app.executableURL,
                  executableURL.lastPathComponent.contains("Ikemen_GO") {
            // Fallback check by name
            print("Ikemen GO terminated: \(app.localizedName ?? "unknown")")
            launchedAppPID = nil
            engineState = .idle
            NotificationCenter.default.post(name: .gameStatusChanged, object: nil)
        }
    }
    
    /// The game keeps running when this app quits, so it can already be open at launch
    private func detectRunningGame() {
        guard let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.executableURL?.lastPathComponent.contains("Ikemen_GO") == true
        }) else { return }
        launchedAppPID = app.processIdentifier
        engineState = .running
    }
    
    private func setupCollectionObserver() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleCollectionActivated(_:)),
            name: .collectionActivated,
            object: nil
        )
    }
    
    @objc private func handleCollectionActivated(_ notification: Notification) {
        guard let collection = notification.object as? Collection,
              let engineDir = workingDirectory else {
            return
        }
        
        // Validate collection first
        let missing = SelectDefGenerator.validateCollection(collection, ikemenPath: engineDir)
        if !missing.isEmpty {
            let message = "Collection includes \(missing.count) missing characters: \(missing.joined(separator: ", "))"
            print("Activation Warning: \(message)")
            // Future: Show alert to user? For now proceed but log it.
        }
        
        // Remember the main roster's look, so it can come back later
        if !collection.isDefault, !RosterSwitcher.isMainRosterSetAside(in: engineDir) {
            rememberMainLook(in: engineDir)
        }
        
        // Swap in the collection's roster
        let mainName = CollectionStore.shared.collections.first { $0.isDefault }?.name ?? ""
        let result = Result { try RosterSwitcher.activate(collection, in: engineDir, mainName: mainName) }
        
        switch result {
        case .success:
            print("Successfully activated collection: \(collection.name)")
            
            let problems = applyLook(of: collection)
            guard problems.isEmpty else {
                DispatchQueue.main.async {
                    ToastManager.shared.showError(title: "Collection activated without its look", subtitle: problems.joined(separator: "\n"))
                }
                return
            }
            
            DispatchQueue.main.async {
                ToastManager.shared.showSuccess(
                    title: "Collection activated",
                    subtitle: collection.name,
                    actionTitle: "Launch",
                    action: {
                        try? IkemenBridge.shared.launchEngine()
                    }
                )
            }
            
        case .failure(let error):
            print("Failed to activate collection: \(error)")
            DispatchQueue.main.async {
                ToastManager.shared.showError(title: "Failed to activate collection", subtitle: error.localizedDescription)
            }
        }
    }
    
    // MARK: - Engine Discovery
    
    private func findEngine() {
        // Tests bring their own game folders
        if AppSettings.isRunningTests { return }
        
        // Use the folder the user chose, if it's still there
        if AppSettings.shared.hasValidIkemenGOInstallation, let savedPath = AppSettings.shared.ikemenGOPath {
            setWorkingDirectory(savedPath)
            return
        }
        
        // Check for bundled engine
        if let bundledEngine = Bundle.main.url(forResource: "Ikemen_GO_MacOSARM", withExtension: nil, subdirectory: "Ikemen-GO") {
            setWorkingDirectory(bundledEngine.deletingLastPathComponent())
            return
        }
        
        // Check for bundled .app
        if let bundledApp = Bundle.main.url(forResource: "I.K.E.M.E.N-Go", withExtension: "app", subdirectory: "Ikemen-GO") {
            // Working directory should be where the content is (parent of .app)
            setWorkingDirectory(bundledApp.deletingLastPathComponent())
            return
        }
        
        #if DEBUG
        // Development fallback - look in workspace
        let devFolder = URL(fileURLWithPath: "/Users/davidphillips/Sites/macmame/Ikemen-GO")
        if Self.findEngine(in: devFolder) != nil {
            setWorkingDirectory(devFolder)
            return
        }
        #endif
        
        print("Warning: Ikemen GO engine not found")
    }
    
    // MARK: - Content Management
    
    /// What a scan of the game folder found
    private struct Library {
        var characters: [CharacterInfo] = []
        /// Characters in the order of the main roster, which differs while another collection is active
        var mainRosterCharacters: [CharacterInfo] = []
        var stages: [StageInfo] = []
        var screenpacks: [ScreenpackInfo] = []
        var lifebars: [ScreenpackInfo] = []
        var renames: [(from: String, to: String)] = []
    }
    
    private let loadQueue = DispatchQueue(label: "com.ikemenlab.library", qos: .userInitiated)
    private let loadLock = NSLock()
    private var isLoadWaiting = false
    private var loadCompletions: [() -> Void] = []
    
    /// Reload all content from disk in the background.
    /// Requests that come in while one is waiting to start share its scan.
    /// - Parameter completion: Called on the main thread once the published content is up to date
    func loadContent(completion: (() -> Void)? = nil) {
        loadLock.lock()
        if let completion = completion { loadCompletions.append(completion) }
        let startsLoad = !isLoadWaiting
        isLoadWaiting = true
        loadLock.unlock()
        guard startsLoad else { return }
        
        loadQueue.async { [weak self] in
            guard let self = self else { return }
            self.loadLock.lock()
            self.isLoadWaiting = false
            let completions = self.loadCompletions
            self.loadCompletions = []
            self.loadLock.unlock()
            
            let folder = self.engineWorkingDirectory
            let library = folder.map(self.scan)
            DispatchQueue.main.async {
                // The person may have picked another folder meanwhile, which has its own scan coming
                if let library = library, folder == self.engineWorkingDirectory {
                    self.publish(library)
                }
                completions.forEach { $0() }
            }
        }
    }
    
    private func scan(_ workingDir: URL) -> Library {
        var library = Library()
        loadCharacters(in: workingDir, into: &library)
        library.stages = loadStages(in: workingDir)
        library.screenpacks = loadScreenpacks(in: workingDir)
        
        // Lifebars inside a screenpack are listed too, because any screenpack can use them
        library.lifebars = Lifebars.installed(in: workingDir).map {
            ScreenpackInfo(lifebars: $0, isActive: Lifebars.isActive($0, in: workingDir))
        }
        
        do {
            library.renames = try MetadataStore.shared.sync(characters: library.characters, stages: library.stages, in: workingDir)
            for rename in library.renames {
                SelectDefManager.shared.updateSelectDefEntry(from: rename.from, to: rename.to, in: workingDir)
            }
            if !library.renames.isEmpty {
                // Their roster status changed
                loadCharacters(in: workingDir, into: &library)
            }
        } catch {
            print("Failed to sync library: \(error)")
        }
        return library
    }
    
    private func publish(_ library: Library) {
        characters = library.characters
        stages = library.stages
        screenpacks = library.screenpacks
        lifebars = library.lifebars
        
        for rename in library.renames {
            CollectionStore.shared.renameCharacter(from: rename.from, to: rename.to)
        }
        CollectionStore.shared.syncDefaultCollection(
            characters: library.mainRosterCharacters.map { (folder: $0.directory.lastPathComponent, def: $0.defFile.lastPathComponent) },
            stages: library.stages.map(\.collectionEntry)
        )
        CollectionStore.shared.refreshSmartCollections()
        if let folder = workingDirectory, CollectionStore.shared.activeCollection?.isDefault == true,
           !RosterSwitcher.isMainRosterSetAside(in: folder) {
            // The person can change these outside the app too
            rememberMainLook(in: folder)
        }
        NotificationCenter.default.post(name: .libraryLoaded, object: nil)
    }
    
    /// Load all characters from the chars directory
    private func loadCharacters(in workingDir: URL, into library: inout Library) {
        let (activeSet, disabledSet) = SelectDefManager.shared.characterStatus(in: workingDir)
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: workingDir.appendingPathComponent("chars"),
            includingPropertiesForKeys: [.isDirectoryKey],
            options: .skipsHiddenFiles
        )) ?? []
        
        let found = folders.compactMap { folder -> CharacterInfo? in
            guard let defFile = DEFParser.mainCharacterDef(in: folder) else { return nil }
            let key = folder.lastPathComponent.lowercased()
            let status: ContentStatus = activeSet.contains(key) ? .active : disabledSet.contains(key) ? .disabled : .unregistered
            return CharacterInfo(directory: folder, defFile: defFile, status: status)
        }
        
        let order = SelectDefManager.shared.readCharacterOrder(from: workingDir)
        let mainOrder = SelectDefManager.shared.readMainCharacterOrder(from: workingDir)
        library.characters = sortCharactersBy(selectDefOrder: order, characters: found)
        library.mainRosterCharacters = mainOrder == order
            ? library.characters
            : sortCharactersBy(selectDefOrder: mainOrder, characters: found)
        print("Loaded \(found.count) characters")
    }
    
    /// Sort characters according to select.def order, with any unlisted characters at the end alphabetically
    private func sortCharactersBy(selectDefOrder: [String], characters: [CharacterInfo]) -> [CharacterInfo] {
        var result: [CharacterInfo] = []
        var remaining = characters
        
        // First, add characters in select.def order
        for folderName in selectDefOrder {
            if let index = remaining.firstIndex(where: { $0.directory.lastPathComponent.lowercased() == folderName.lowercased() }) {
                result.append(remaining[index])
                remaining.remove(at: index)
            }
        }
        
        // Add remaining characters (not in select.def) alphabetically at the end
        let sortedRemaining = remaining.sorted { $0.displayName.lowercased() < $1.displayName.lowercased() }
        result.append(contentsOf: sortedRemaining)
        
        return result
    }
    
    /// Load all stages from the stages directory
    private func loadStages(in workingDir: URL) -> [StageInfo] {
        var foundStages: [StageInfo] = []
        let fileManager = FileManager.default
        let engineStagesPath = workingDir.appendingPathComponent("stages")
        
        // Parse select.def for stage status
        let (activeSet, disabledSet) = SelectDefManager.shared.stageStatus(in: workingDir)
        
        // Helper to determine status
        func getStatus(for defURL: URL) -> ContentStatus {
             let path = defURL.path
             let root = workingDir.path
             
             if path.hasPrefix(root) {
                 var relative = String(path.dropFirst(root.count))
                 if relative.hasPrefix("/") { relative = String(relative.dropFirst()) }
                 let key = relative.replacingOccurrences(of: "\\", with: "/").lowercased()
                 
                 if activeSet.contains(key) { return .active }
                 if disabledSet.contains(key) { return .disabled }
             }
             return .unregistered
        }
        
        // Search for .def files at top level and one level deep (in subdirectories)
        guard let stageItems = try? fileManager.contentsOfDirectory(at: engineStagesPath, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return []
        }
        
        for item in stageItems {
            // Check if it's a .def file at top level
            if item.pathExtension.lowercased() == "def" {
                if DEFParser.isValidStageDefFile(item) {
                    let status = getStatus(for: item)
                    let stageInfo = StageInfo(defFile: item, status: status)
                    foundStages.append(stageInfo)
                }
            }
            
            // Check if it's a directory - look for .def files inside
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: item.path, isDirectory: &isDirectory), isDirectory.boolValue {
                if let subItems = try? fileManager.contentsOfDirectory(at: item, includingPropertiesForKeys: nil) {
                    for subItem in subItems where subItem.pathExtension.lowercased() == "def" {
                        if DEFParser.isValidStageDefFile(subItem) {
                            let status = getStatus(for: subItem)
                            let stageInfo = StageInfo(defFile: subItem, status: status)
                            foundStages.append(stageInfo)
                        }
                    }
                }
            }
        }
        
        print("Loaded \(foundStages.count) stages")
        return foundStages.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }
    
    /// Load all screenpacks from the data directory
    private func loadScreenpacks(in workingDir: URL) -> [ScreenpackInfo] {
        let data = workingDir.appendingPathComponent("data")
        let activePath = ActiveScreenpack.path(in: workingDir).lowercased()
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: data, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        
        // The default screenpack sits directly in data/
        let paths = ["data/system.def"] + folders.map { "data/\($0.lastPathComponent)/system.def" }
        return paths
            .filter { FileManager.default.fileExists(atPath: workingDir.appendingPathComponent($0).path) }
            .map { ScreenpackInfo(defFile: workingDir.appendingPathComponent($0), isActive: $0.lowercased() == activePath) }
            .sorted {
                // Active first, then alphabetical
                if $0.isActive != $1.isActive { return $0.isActive }
                return $0.name.lowercased() < $1.name.lowercased()
            }
    }
    
    // MARK: - Screenpack and Lifebars
    
    /// Load a screenpack, and remember it for the active collection
    func setActiveScreenpack(_ screenpack: ScreenpackInfo) throws {
        guard let workingDir = engineWorkingDirectory else { throw IkemenError.engineNotFound }
        let path = screenpack.collectionPath
        
        // Lifebars are set per screenpack, so the old one gets its own back
        try Lifebars.activate(nil, in: workingDir)
        try loadScreenpack(path, in: workingDir)
        updateActiveCollection {
            $0.screenpackPath = path
            $0.lifebarsPath = nil
        }
        loadContent()
    }
    
    /// Show other lifebars with the active screenpack, and remember them for the active collection
    /// - Parameter path: Path of the .def below the game folder
    func setActiveLifebars(_ path: String) throws {
        guard let workingDir = engineWorkingDirectory else { throw IkemenError.engineNotFound }
        try Lifebars.activate(path, in: workingDir)
        let isCustomized = Lifebars.isCustomized(in: workingDir)
        updateActiveCollection { $0.lifebarsPath = isCustomized ? path : nil }
        loadContent()
    }
    
    /// Load the screenpack and lifebars a collection asks for.
    /// Without a screenpack of its own it uses the main roster's.
    /// - Returns: What went wrong, if anything
    @discardableResult
    func applyLook(of collection: Collection) -> [String] {
        guard let workingDir = engineWorkingDirectory else { return [] }
        let mainPath = CollectionStore.shared.collections.first { $0.isDefault }?.screenpackPath
        let screenpackPath = [collection.screenpackPath, mainPath].compactMap { $0 }.first { !$0.isEmpty }
        
        var problems: [String] = []
        func attempt(_ step: () throws -> Void) {
            do { try step() } catch { problems.append(error.localizedDescription) }
        }
        attempt { try Lifebars.activate(nil, in: workingDir) }
        if let screenpackPath = screenpackPath {
            attempt { try loadScreenpack(screenpackPath, in: workingDir) }
        }
        if let lifebarsPath = collection.lifebarsPath, !lifebarsPath.isEmpty {
            attempt { try Lifebars.activate(lifebarsPath, in: workingDir) }
        }
        loadContent()
        return problems
    }
    
    private func loadScreenpack(_ path: String, in workingDir: URL) throws {
        // Screenpacks bring their own roster file, but the game should use the one this app manages
        if path != "data" {
            ContentInstaller.shared.redirectScreenpackToGlobalSelectDef(screenpackPath: workingDir.appendingPathComponent(path))
        }
        try ActiveScreenpack.activate(path, in: workingDir)
    }
    
    /// Note the screenpack and lifebars in use as the main roster's
    private func rememberMainLook(in workingDir: URL) {
        guard var main = CollectionStore.shared.collections.first(where: { $0.isDefault }) else { return }
        let path = ActiveScreenpack.path(in: workingDir)
        let screenpackPath = path.hasSuffix("/system.def") ? String(path.dropLast("/system.def".count)) : path
        let lifebarsPath = Lifebars.isCustomized(in: workingDir) ? Lifebars.activePath(in: workingDir) : nil
        guard (main.screenpackPath, main.lifebarsPath) != (screenpackPath, lifebarsPath) else { return }
        main.screenpackPath = screenpackPath
        main.lifebarsPath = lifebarsPath
        CollectionStore.shared.update(main)
    }
    
    private func updateActiveCollection(_ change: (inout Collection) -> Void) {
        guard var collection = CollectionStore.shared.activeCollection else { return }
        change(&collection)
        CollectionStore.shared.update(collection)
    }
    
    // MARK: - Engine Control
    
    /// Launch Ikemen GO
    func launchEngine() throws {
        guard let workingDir = engineWorkingDirectory else {
            throw IkemenError.engineNotFound
        }
        
        // Don't launch if already running
        if case .running = engineState {
            print("Engine already running")
            return
        }
        
        guard let engine = enginePath, FileManager.default.fileExists(atPath: engine.path) else {
            throw IkemenError.engineNotFound
        }
        engineState = .launching
        
        guard engine.pathExtension == "app" else {
            try launchBinary(engine, in: workingDir)
            return
        }
        
        // Use NSWorkspace to properly launch the .app bundle
        // This is the correct way to launch macOS apps with proper window server integration
        let workspace = NSWorkspace.shared
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        
        workspace.openApplication(at: engine, configuration: configuration) { [weak self] runningApp, error in
            if let error = error {
                print("Failed to launch Ikemen GO: \(error.localizedDescription)")
                DispatchQueue.main.async {
                    self?.engineState = .error(error)
                    self?.launchedAppPID = nil
                    NotificationCenter.default.post(name: .gameStatusChanged, object: nil)
                }
            } else if let app = runningApp {
                print("Ikemen GO launched successfully: \(app.localizedName ?? "unknown") (PID: \(app.processIdentifier))")
                DispatchQueue.main.async {
                    self?.launchedAppPID = app.processIdentifier
                    self?.engineState = .running
                    NotificationCenter.default.post(name: .gameStatusChanged, object: nil)
                }
            }
        }
    }
    
    /// Run a bare binary, which has to start in the game folder to find its content
    private func launchBinary(_ binary: URL, in workingDir: URL) throws {
        let process = Process()
        process.executableURL = binary
        process.currentDirectoryURL = workingDir
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] process in
            DispatchQueue.main.async {
                guard let self = self, self.ikemenProcess === process else { return }
                self.ikemenProcess = nil
                self.engineState = .terminated(process.terminationReason == .exit ? process.terminationStatus : 0)
                NotificationCenter.default.post(name: .gameStatusChanged, object: nil)
            }
        }
        do {
            try process.run()
        } catch {
            engineState = .idle
            throw IkemenError.engineLaunchFailed(error.localizedDescription)
        }
        ikemenProcess = process
        engineState = .running
        NotificationCenter.default.post(name: .gameStatusChanged, object: nil)
    }
    
    /// Terminate the running engine
    func terminateEngine() {
        // Find running Ikemen GO instances by name since we launched via NSWorkspace
        let runningApps = NSWorkspace.shared.runningApplications
        
        var terminated = false
        for app in runningApps {
            // Check for Ikemen GO by executable name or bundle name
            if let executableURL = app.executableURL,
               executableURL.lastPathComponent.contains("Ikemen_GO") {
                app.terminate()
                terminated = true
                print("Terminating Ikemen GO: \(app.localizedName ?? "unknown")")
            }
        }
        
        // Also try the old process reference if we have one
        if let process = ikemenProcess, process.isRunning {
            process.terminate()
            terminated = true
        }
        
        ikemenProcess = nil
        launchedAppPID = nil
        
        if terminated {
            DispatchQueue.main.async {
                self.engineState = .idle
            }
            print("Ikemen GO terminated")
        } else {
            print("No running Ikemen GO instance found")
            // Still reset state in case we're out of sync
            DispatchQueue.main.async {
                self.engineState = .idle
            }
        }
    }
    
    /// Check if engine is currently running
    var isEngineRunning: Bool {
        if case .running = engineState {
            return true
        }
        return false
    }
}
