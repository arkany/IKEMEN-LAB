import Foundation
import AppKit
import os.log

// MARK: - Select Def Manager

/// Manages all reading and writing of select.def — the configuration file that controls
/// which characters and stages appear in IKEMEN GO.
/// Handles adding, removing, enabling/disabling, and reordering entries.
public final class SelectDefManager {
    
    // MARK: - Singleton
    
    public static let shared = SelectDefManager()
    
    // MARK: - Properties
    
    private let fileManager = FileManager.default
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.ikemenlab", category: "SelectDefManager")
    
    // MARK: - Initialization
    
    private init() {}
    
    // MARK: - File Access
    
    /// Serializes edits, since installs run on background queues
    private let lock = NSRecursiveLock()
    
    /// Files already backed up since the app started
    private var backedUpPaths: Set<String> = []
    
    private func mainSelectDef(in workingDir: URL) -> URL {
        workingDir.appendingPathComponent("data/select.def")
    }
    
    /// Apply an edit to a select.def, writing it only if something changed.
    /// The file is backed up before the first change in each app session.
    /// - Returns: true if the file changed
    @discardableResult
    private func edit(_ url: URL, _ change: (inout SelectDefDocument) -> Void) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        
        guard fileManager.fileExists(atPath: url.path) else {
            throw IkemenError.selectDefNotFound
        }
        
        var document = try SelectDefDocument(contentsOf: url)
        let original = document.text
        change(&document)
        guard document.text != original else { return false }
        
        if !backedUpPaths.contains(url.path), SelectDefGenerator.createBackup(of: url) != nil {
            backedUpPaths.insert(url.path)
        }
        try document.write(to: url)
        return true
    }
    
    /// Create an empty roster file if there is none
    private func createSelectDefIfMissing(at url: URL) throws {
        lock.lock()
        defer { lock.unlock() }
        guard !fileManager.fileExists(atPath: url.path) else { return }
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "[Characters]\n\n[ExtraStages]\n".write(to: url, atomically: true, encoding: .utf8)
    }
    
    /// The roster the game uses, plus the main roster while a collection stands in for it
    private func rosterFiles(in workingDir: URL) -> [URL] {
        let active = mainSelectDef(in: workingDir)
        let main = RosterSwitcher.mainRoster(in: workingDir)
        return main == active ? [active] : [active, main]
    }
    
    private func read(_ url: URL) -> SelectDefDocument? {
        lock.lock()
        defer { lock.unlock() }
        return try? SelectDefDocument(contentsOf: url)
    }
    
    // MARK: - Status
    
    /// Character folders (lowercased) that are active or commented out
    public func characterStatus(in workingDir: URL) -> (active: Set<String>, disabled: Set<String>) {
        status(in: workingDir, section: SelectDefDocument.charactersSection) { $0.characterFolder }
    }
    
    /// Stage paths as written in select.def (lowercased) that are active or commented out
    public func stageStatus(in workingDir: URL) -> (active: Set<String>, disabled: Set<String>) {
        status(in: workingDir, section: SelectDefDocument.stagesSection) { $0.path }
    }
    
    private func status(in workingDir: URL, section: String, key: (SelectDefDocument.Entry) -> String) -> (active: Set<String>, disabled: Set<String>) {
        var active = Set<String>()
        var disabled = Set<String>()
        for entry in read(mainSelectDef(in: workingDir))?.entries(in: section) ?? [] {
            if entry.isDisabled {
                disabled.insert(key(entry).lowercased())
            } else {
                active.insert(key(entry).lowercased())
            }
        }
        return (active, disabled)
    }
    
    // MARK: - Entry Updates
    
    /// Update select.def when a character or stage folder is renamed
    func updateSelectDefEntry(from oldName: String, to newName: String, in workingDir: URL) {
        for file in rosterFiles(in: workingDir) {
            updateSelectDefEntry(from: oldName, to: newName, inFile: file)
        }
    }
    
    private func updateSelectDefEntry(from oldName: String, to newName: String, inFile file: URL) {
        do {
            try edit(file) { document in
                for entry in document.entries(in: SelectDefDocument.charactersSection)
                where entry.characterFolder.lowercased() == oldName.lowercased() {
                    var parts = entry.path.split(separator: "/").map(String.init)
                    if parts.count == 1 {
                        // "kfm" means kfm/kfm.def, and the file keeps its name
                        parts = [newName, "\(oldName).def"]
                    } else {
                        let index = parts[0].lowercased() == "chars" ? 1 : 0
                        parts[index] = newName
                        if parts.count == index + 1 { parts.append("\(oldName).def") }
                    }
                    document.setPath(parts.joined(separator: "/"), for: entry)
                }
                
                for entry in document.entries(in: SelectDefDocument.stagesSection) {
                    var parts = entry.path.split(separator: "/").map(String.init)
                    guard parts.count > 2, parts[0].lowercased() == "stages",
                          parts[1].lowercased() == oldName.lowercased() else { continue }
                    parts[1] = newName
                    document.setPath(parts.joined(separator: "/"), for: entry)
                }
            }
        } catch {
            Self.logger.error("Failed to update select.def entry: \(error.localizedDescription)")
        }
    }
    
    /// Read the character order from select.def
    /// Returns an array of character folder names in the order they appear
    public func readCharacterOrder(from workingDir: URL) -> [String] {
        characterOrder(in: mainSelectDef(in: workingDir))
    }
    
    /// Character order of the main roster, also while another collection is active
    func readMainCharacterOrder(from workingDir: URL) -> [String] {
        characterOrder(in: RosterSwitcher.mainRoster(in: workingDir))
    }
    
    private func characterOrder(in file: URL) -> [String] {
        var characters: [String] = []
        for entry in read(file)?.entries(in: SelectDefDocument.charactersSection) ?? []
        where !entry.isDisabled && !characters.contains(entry.characterFolder) {
            characters.append(entry.characterFolder)
        }
        return characters
    }
    
    /// Reorder characters in select.def to match the given order
    /// - Parameters:
    ///   - newOrder: Array of character folder names in desired order
    ///   - workingDir: The Ikemen GO working directory
    public func reorderCharacters(_ newOrder: [String], in workingDir: URL) throws {
        try edit(mainSelectDef(in: workingDir)) { $0.reorderCharacters(newOrder) }
        Self.logger.info("Reordered characters in select.def")
    }
    
    // MARK: - Adding Entries
    
    /// Add a character to all select.def files (main and screenpacks)
    public func addCharacterToSelectDef(_ charEntry: String, in workingDir: URL) throws {
        // Add to main select.def
        let selectDef = mainSelectDef(in: workingDir)
        try createSelectDefIfMissing(at: selectDef)
        for file in rosterFiles(in: workingDir) {
            try addCharacterToSelectDefFile(charEntry, selectDefPath: file)
        }
        
        // Also add to all screenpack select.def files
        let dataDir = workingDir.appendingPathComponent("data")
        if let contents = try? fileManager.contentsOfDirectory(at: dataDir, includingPropertiesForKeys: [.isDirectoryKey]) {
            for item in contents {
                var isDir: ObjCBool = false
                if fileManager.fileExists(atPath: item.path, isDirectory: &isDir), isDir.boolValue {
                    let screenpackSelectDef = item.appendingPathComponent("select.def")
                    if fileManager.fileExists(atPath: screenpackSelectDef.path) {
                        do {
                            try addCharacterToSelectDefFile(charEntry, selectDefPath: screenpackSelectDef)
                        } catch {
                            Self.logger.warning("Failed to add character to screenpack select.def: \(error.localizedDescription)")
                        }
                    }
                }
            }
        }
    }
    
    /// Add a character to a specific select.def file
    /// New characters go at the top of the roster, where they're easy to find
    func addCharacterToSelectDefFile(_ charEntry: String, selectDefPath: URL) throws {
        guard fileManager.fileExists(atPath: selectDefPath.path) else {
            Self.logger.warning("select.def not found at \(selectDefPath.path)")
            return
        }
        
        let folder = charEntry.split(separator: "/").first.map { $0.lowercased() } ?? charEntry.lowercased()
        try edit(selectDefPath) { document in
            let isListed = document.entries(in: SelectDefDocument.charactersSection)
                .contains { !$0.isDisabled && $0.characterFolder.lowercased() == folder }
            if !isListed {
                document.insert(charEntry, in: SelectDefDocument.charactersSection, header: "Characters")
            }
        }
    }
    
    /// Point a character's entries at another .def if the one they name is gone, keeping their options
    func repairCharacterEntry(folder: String, entry newEntry: String, in workingDir: URL) {
        let chars = workingDir.appendingPathComponent("chars")
        for file in rosterFiles(in: workingDir) {
            do {
                try edit(file) { document in
                    for entry in document.entries(in: SelectDefDocument.charactersSection)
                    where entry.characterFolder.lowercased() == folder.lowercased() {
                        let path = entry.path.lowercased().hasPrefix("chars/") ? String(entry.path.dropFirst(6)) : entry.path
                        let def = path.lowercased().hasSuffix(".def") ? path : "\(path)/\(path).def"
                        if !fileManager.fileExists(atPath: chars.appendingPathComponent(def).path) {
                            document.setPath(newEntry, for: entry)
                        }
                    }
                }
            } catch {
                Self.logger.warning("Failed to refresh roster entry for \(folder): \(error.localizedDescription)")
            }
        }
    }
    
    /// Add a stage to select.def
    /// - Parameter stageName: Path below stages/ without the extension (e.g. "Bifrost" or "Bifrost/Bifrost")
    public func addStageToSelectDef(_ stageName: String, in workingDir: URL) throws {
        let stageEntry = "stages/\(stageName).def"
        let selectDef = mainSelectDef(in: workingDir)
        try createSelectDefIfMissing(at: selectDef)
        for file in rosterFiles(in: workingDir) {
            try edit(file) { document in
                let isListed = document.entries(in: SelectDefDocument.stagesSection)
                    .contains { !$0.isDisabled && $0.path.lowercased() == stageEntry.lowercased() }
                if !isListed {
                    document.insert(stageEntry, in: SelectDefDocument.stagesSection, header: "ExtraStages")
                }
            }
        }
    }
    
    // MARK: - Stage Management
    
    /// Disable a stage in select.def by commenting it out
    /// - Returns: true if successfully disabled
    @discardableResult
    public func disableStage(_ stage: StageInfo, in workingDir: URL) throws -> Bool {
        try setStage(stage, disabled: true, in: workingDir)
    }
    
    /// Enable a previously disabled stage in select.def by uncommenting it
    /// - Returns: true if successfully enabled
    @discardableResult
    public func enableStage(_ stage: StageInfo, in workingDir: URL) throws -> Bool {
        try setStage(stage, disabled: false, in: workingDir)
    }
    
    private func setStage(_ stage: StageInfo, disabled: Bool, in workingDir: URL) throws -> Bool {
        let paths = buildStagePaths(for: stage, in: workingDir)
        return try edit(mainSelectDef(in: workingDir)) { document in
            for entry in document.entries(in: SelectDefDocument.stagesSection) where paths.contains(entry.path.lowercased()) {
                document.setDisabled(disabled, for: entry)
            }
        }
    }
    
    /// Remove a stage completely (delete files and remove from select.def)
    /// - Parameters:
    ///   - stage: The stage to remove
    ///   - workingDir: The Ikemen GO working directory
    public func removeStage(_ stage: StageInfo, in workingDir: URL) throws {
        // First remove from select.def
        try removeStageFromSelectDef(stage, in: workingDir)
        
        // Remove from metadata database
        do {
            try MetadataStore.shared.deleteStage(id: stage.id)
        } catch {
            Self.logger.warning("Failed to remove stage metadata: \(error.localizedDescription)")
        }
        
        // Then move the stage files to Trash
        let stageDir = stage.defFile.deletingLastPathComponent()
        
        // Check if the stage is in its own subdirectory or at root of stages/
        let stagesDir = workingDir.appendingPathComponent("stages")
        
        if stageDir.path == stagesDir.path {
            // Stage files are at root of stages/ - just trash the .def and .sff files
            do {
                try fileManager.trashItem(at: stage.defFile, resultingItemURL: nil)
            } catch {
                Self.logger.error("Failed to trash stage DEF file: \(error.localizedDescription)")
            }
            if let sffFile = stage.sffFile {
                do {
                    try fileManager.trashItem(at: sffFile, resultingItemURL: nil)
                } catch {
                    Self.logger.error("Failed to trash stage SFF file: \(error.localizedDescription)")
                }
            }
            Self.logger.info("Moved stage files to Trash: \(stage.defFile.lastPathComponent)")
        } else {
            // Stage is in its own subdirectory - trash the whole directory
            try fileManager.trashItem(at: stageDir, resultingItemURL: nil)
            Self.logger.info("Moved stage directory to Trash: \(stageDir.lastPathComponent)")
        }
        
        NotificationCenter.default.post(name: .contentChanged, object: nil)
    }
    
    /// Remove a stage entry from select.def, whether commented out or not
    func removeStageFromSelectDef(_ stage: StageInfo, in workingDir: URL) throws {
        let paths = buildStagePaths(for: stage, in: workingDir)
        for file in rosterFiles(in: workingDir) where fileManager.fileExists(atPath: file.path) {
            try edit(file) { document in
                document.remove(document.entries(in: SelectDefDocument.stagesSection).filter { paths.contains($0.path.lowercased()) })
            }
        }
    }
    
    /// Check if a stage is disabled (commented out) in select.def
    public func isStageDisabled(_ stage: StageInfo, in workingDir: URL) -> Bool {
        let paths = buildStagePaths(for: stage, in: workingDir)
        return !stageStatus(in: workingDir).disabled.isDisjoint(with: paths)
    }
    
    /// Build possible path variations (lowercased) for a stage to match in select.def
    private func buildStagePaths(for stage: StageInfo, in workingDir: URL) -> Set<String> {
        var paths: [String] = []
        
        let stagesDir = workingDir.appendingPathComponent("stages")
        let defPath = stage.defFile.path
        
        // Try to get relative path from stages directory
        if defPath.hasPrefix(stagesDir.path) {
            let relativePath = String(defPath.dropFirst(stagesDir.path.count + 1)) // +1 for "/"
            paths.append("stages/\(relativePath)")
            paths.append(relativePath)
        }
        
        // Also try just the filename
        paths.append(stage.defFile.lastPathComponent)
        
        // Try folder/filename format for stages in subdirectories
        let parentDir = stage.defFile.deletingLastPathComponent().lastPathComponent
        if parentDir != "stages" {
            paths.append("stages/\(parentDir)/\(stage.defFile.lastPathComponent)")
            paths.append("\(parentDir)/\(stage.defFile.lastPathComponent)")
        }
        
        return Set(paths.map { $0.lowercased() })
    }
    
    // MARK: - Character Management
    
    /// Disable a character in select.def by commenting it out
    /// - Returns: true if successfully disabled
    @discardableResult
    public func disableCharacter(_ character: CharacterInfo, in workingDir: URL) throws -> Bool {
        try setCharacter(character, disabled: true, in: workingDir)
    }
    
    /// Enable a previously disabled character in select.def by uncommenting it
    /// - Returns: true if successfully enabled
    @discardableResult
    public func enableCharacter(_ character: CharacterInfo, in workingDir: URL) throws -> Bool {
        try setCharacter(character, disabled: false, in: workingDir)
    }
    
    private func setCharacter(_ character: CharacterInfo, disabled: Bool, in workingDir: URL) throws -> Bool {
        let folder = character.path.lastPathComponent.lowercased()
        return try edit(mainSelectDef(in: workingDir)) { document in
            for entry in document.entries(in: SelectDefDocument.charactersSection) where entry.characterFolder.lowercased() == folder {
                document.setDisabled(disabled, for: entry)
            }
        }
    }
    
    /// Check if a character is disabled (commented out) in select.def
    public func isCharacterDisabled(_ character: CharacterInfo, in workingDir: URL) -> Bool {
        characterStatus(in: workingDir).disabled.contains(character.path.lastPathComponent.lowercased())
    }
    
    /// Remove a character from select.def and move files to Trash
    /// - Parameters:
    ///   - character: The character to remove
    ///   - workingDir: The Ikemen GO working directory
    public func removeCharacter(_ character: CharacterInfo, in workingDir: URL) throws {
        // First remove from select.def
        try removeCharacterFromSelectDef(character, in: workingDir)
        
        // Remove from metadata database
        do {
            try MetadataStore.shared.deleteCharacter(id: character.id)
        } catch {
            Self.logger.warning("Failed to remove character metadata: \(error.localizedDescription)")
        }
        
        // Then move the character directory to Trash
        try fileManager.trashItem(at: character.path, resultingItemURL: nil)
        Self.logger.info("Moved character directory to Trash: \(character.path.lastPathComponent)")
        
        // Notify that content has changed
        NotificationCenter.default.post(name: .contentChanged, object: nil)
    }
    
    /// Remove a character entry from select.def, whether commented out or not
    func removeCharacterFromSelectDef(_ character: CharacterInfo, in workingDir: URL) throws {
        let folder = character.path.lastPathComponent.lowercased()
        for file in rosterFiles(in: workingDir) where fileManager.fileExists(atPath: file.path) {
            try edit(file) { document in
                document.remove(document.entries(in: SelectDefDocument.charactersSection).filter { $0.characterFolder.lowercased() == folder })
            }
        }
    }
}
