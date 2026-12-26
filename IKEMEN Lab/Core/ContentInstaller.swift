import Foundation
import AppKit
import os.log

// MARK: - Install Report

/// One character, stage, screenpack or lifebar set that was installed
struct InstalledItem {
    enum Kind: String {
        case character, stage, screenpack, lifebars
        
        func counted(_ count: Int) -> String {
            self == .lifebars ? "\(count) lifebar set\(count == 1 ? "" : "s")" : "\(count) \(rawValue)\(count == 1 ? "" : "s")"
        }
    }
    
    let kind: Kind
    /// Name to show
    let name: String
    /// How the library refers to it: a folder name, or a stage's path below stages/
    let entry: String
    let isUpdate: Bool
    var warnings: [String] = []
}

/// What an install did
struct InstallReport {
    var items: [InstalledItem] = []
    var failures: [(name: String, reason: String)] = []
    
    var warnings: [String] {
        items.count == 1
            ? items[0].warnings
            : items.flatMap { item in item.warnings.map { "\(item.name): \($0)" } }
    }
    
    /// What was installed, in one line
    var title: String {
        guard let first = items.first else { return "Nothing was installed" }
        let verb = items.allSatisfy(\.isUpdate) ? "Updated" : "Installed"
        if items.count == 1 {
            return "\(verb) \(first.kind.rawValue): \(first.name)"
        }
        let kinds: [InstalledItem.Kind] = [.character, .stage, .screenpack, .lifebars]
        let counts = kinds.compactMap { kind -> String? in
            let count = items.filter { $0.kind == kind }.count
            return count == 0 ? nil : kind.counted(count)
        }
        return "\(verb) \(counts.joined(separator: ", "))"
    }
    
    /// Things to check, or nil if all went well
    var problems: String? {
        let lines = failures.map { "\($0.name) failed: \($0.reason)" } + warnings
        guard !lines.isEmpty else { return nil }
        let shown = lines.prefix(3).joined(separator: "\n")
        return lines.count > 3 ? shown + "\nand \(lines.count - 3) more" : shown
    }
    
    var message: String {
        guard let problems = problems else { return title }
        return "\(title) ⚠️ \(problems.replacingOccurrences(of: "\n", with: ", "))"
    }
}

// MARK: - Content Installer

/// Handles installation of characters, stages, screenpacks and lifebars from archives or folders.
/// Finds everything a download holds, whatever its layout, and checks it once it's in place.
public final class ContentInstaller {
    
    // MARK: - Singleton
    
    public static let shared = ContentInstaller()
    
    // MARK: - Properties
    
    private let fileManager = FileManager.default
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.ikemenlab", category: "ContentInstaller")
    
    // MARK: - Initialization
    
    private init() {}
    
    // MARK: - Archives
    
    /// Whether a file is an archive the app knows, going by its contents rather than its name
    func isArchive(_ fileURL: URL) -> Bool {
        ArchiveExtractor.format(of: fileURL) != nil
    }
    
    /// A folder to install from. Call `cleanUp` when done with it.
    struct Source {
        let folder: URL
        fileprivate let temporaryFolder: URL?
        
        func cleanUp() {
            if let temporaryFolder = temporaryFolder {
                try? FileManager.default.removeItem(at: temporaryFolder)
            }
        }
    }
    
    /// Extract an archive, or use a folder as it is
    func openSource(_ url: URL) throws -> Source {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw IkemenError.contentNotFound(url.lastPathComponent)
        }
        if isDirectory.boolValue {
            return Source(folder: unwrap(url), temporaryFolder: nil)
        }
        
        // Loose files take their name from the archive
        let temporaryFolder = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let baseName = url.deletingPathExtension().lastPathComponent
        let folder = temporaryFolder.appendingPathComponent(baseName.isEmpty ? "Content" : baseName)
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            try ArchiveExtractor.extract(url, to: folder)
        } catch {
            try? fileManager.removeItem(at: temporaryFolder)
            throw error
        }
        return Source(folder: unwrap(folder), temporaryFolder: temporaryFolder)
    }
    
    /// Folder names that say what kind of content is inside, not what it's called
    private static let genericFolders: Set<String> = ["chars", "stages", "data", "sound", "font", "fonts"]
    
    /// Skip wrapper folders that hold nothing but another folder
    private func unwrap(_ folder: URL) -> URL {
        var current = folder
        for _ in 0..<5 {
            let items = visibleItems(in: current)
            guard items.count == 1, isDirectory(items[0]),
                  !Self.genericFolders.contains(items[0].lastPathComponent.lowercased()) else { break }
            current = items[0]
        }
        return current
    }
    
    private func visibleItems(in folder: URL) -> [URL] {
        ((try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
            .filter { !$0.lastPathComponent.hasPrefix(".") && !$0.lastPathComponent.hasPrefix("__MACOSX") }
            .sorted { $0.lastPathComponent.lowercased() < $1.lastPathComponent.lowercased() }
    }
    
    private func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
    
    // MARK: - Finding Content
    
    /// Something installable inside a download
    struct FoundContent {
        let kind: InstalledItem.Kind
        let folder: URL
        /// Name for the installed folder
        let name: String
        /// Subfolders that hold content of their own
        var excluded: [URL] = []
    }
    
    /// Find everything installable in a folder, however deep it sits
    func findContent(in folder: URL) -> [FoundContent] {
        let found = findContent(in: folder, name: folder.lastPathComponent, depth: 0)
        if !found.isEmpty { return found }
        
        // A character with a .def the app can't make sense of
        let extensions = Set(visibleItems(in: folder).map { $0.pathExtension.lowercased() })
        if !extensions.isDisjoint(with: ["air", "cmd", "cns"]) {
            return [FoundContent(kind: .character, folder: folder, name: folder.lastPathComponent)]
        }
        return []
    }
    
    private func findContent(in folder: URL, name: String, depth: Int) -> [FoundContent] {
        let items = visibleItems(in: folder)
        let defs = items.filter { $0.pathExtension.lowercased() == "def" && !isDirectory($0) }
        
        if defs.contains(where: DEFParser.isScreenpackDefFile) {
            return [FoundContent(kind: .screenpack, folder: folder, name: name)]
        }
        if DEFParser.mainCharacterDef(in: folder) != nil {
            return [FoundContent(kind: .character, folder: folder, name: name)]
        }
        if defs.contains(where: DEFParser.isLifebarDefFile) {
            return [FoundContent(kind: .lifebars, folder: folder, name: name)]
        }
        
        let hasStages = defs.contains(where: DEFParser.isValidStageDefFile)
        var nested: [FoundContent] = []
        var excluded: [URL] = []
        if depth < 6 {
            for subfolder in items where isDirectory(subfolder) {
                let isGeneric = Self.genericFolders.contains(subfolder.lastPathComponent.lowercased())
                var found = findContent(in: subfolder, name: isGeneric ? name : subfolder.lastPathComponent, depth: depth + 1)
                if hasStages {
                    // Stages keep their subfolders, which can hold more stages
                    found.removeAll { $0.kind == .stage }
                }
                if !found.isEmpty { excluded.append(subfolder) }
                nested += found
            }
        }
        if hasStages {
            nested.insert(FoundContent(kind: .stage, folder: folder, name: name, excluded: excluded), at: 0)
        }
        return nested
    }
    
    // MARK: - Content Installation
    
    /// Install everything in an archive or folder.
    /// Throws `duplicateContent` before changing anything if some of it is installed already.
    func install(from url: URL, to workingDir: URL, overwrite: Bool = false) throws -> InstallReport {
        let source = try openSource(url)
        defer { source.cleanUp() }
        return try installFound(in: source.folder, to: workingDir, overwrite: overwrite)
    }
    
    func installFound(in folder: URL, to workingDir: URL, overwrite: Bool) throws -> InstallReport {
        let found = findContent(in: folder)
        guard !found.isEmpty else {
            throw IkemenError.invalidContent("Could not determine content type. The download should hold a character (.def, .sff, .air, .cmd, .cns), a stage (.def, .sff), a screenpack (system.def) or lifebars (fight.def).")
        }
        
        if !overwrite {
            let duplicates = found.compactMap { duplicateName(of: $0, in: workingDir) }
            if !duplicates.isEmpty {
                let shown = duplicates.prefix(5).joined(separator: ", ")
                throw IkemenError.duplicateContent(duplicates.count > 5 ? "\(shown) and \(duplicates.count - 5) more" : shown)
            }
        }
        
        var report = InstallReport()
        for content in found {
            do {
                report.items += try install(content, to: workingDir)
            } catch {
                // Report a lone failure as an error, and keep going through a pack
                if found.count == 1 { throw error }
                report.failures.append((content.name, error.localizedDescription))
            }
        }
        installSharedFiles(from: folder, to: workingDir)
        notifyContentChanged()
        return report
    }
    
    /// Install one item, replacing what is there
    func install(_ content: FoundContent, to workingDir: URL) throws -> [InstalledItem] {
        switch content.kind {
        case .character: return [try installCharacter(content, to: workingDir)]
        case .stage: return try installStages(content, to: workingDir)
        case .screenpack: return [try installScreenpack(content, to: workingDir)]
        case .lifebars: return [try installLifebars(content, to: workingDir)]
        }
    }
    
    /// What an install would replace, or nil if it wouldn't replace anything
    func duplicateName(of content: FoundContent, in workingDir: URL) -> String? {
        switch content.kind {
        case .character:
            let target = characterTarget(for: content, in: workingDir)
            return target.isUpdate ? target.displayName : nil
        case .stage:
            return stageFiles(for: content, in: workingDir).first { $0.action == .replace }?.destination.lastPathComponent
        case .screenpack:
            let destination = workingDir.appendingPathComponent("data/\(content.name)")
            return fileManager.fileExists(atPath: destination.path) ? screenpackName(of: content) : nil
        case .lifebars:
            let target = lifebarsTarget(for: content, in: workingDir)
            return target.isUpdate ? content.name : nil
        }
    }
    
    /// Stages and lifebars often come with a sound/ or font/ folder meant for the game folder.
    /// Add what's missing there, and leave existing files alone because other content may use them.
    private func installSharedFiles(from folder: URL, to workingDir: URL) {
        for item in visibleItems(in: folder) where isDirectory(item) {
            let name = item.lastPathComponent.lowercased()
            guard ["sound", "font"].contains(name), findContent(in: item).isEmpty else { continue }
            for file in files(below: item) {
                let destination = workingDir.appendingPathComponent(name).appendingPathComponent(file.path)
                guard !fileManager.fileExists(atPath: destination.path) else { continue }
                do {
                    try FileTrash.install(file.url, at: destination)
                } catch {
                    Self.logger.warning("Failed to install \(file.path): \(error.localizedDescription)")
                }
            }
        }
    }
    
    /// All visible files below a folder, with their paths relative to it
    private func files(below folder: URL, prefix: String = "", excluding excluded: [URL] = []) -> [(url: URL, path: String)] {
        visibleItems(in: folder).flatMap { item -> [(url: URL, path: String)] in
            let path = prefix + item.lastPathComponent
            guard isDirectory(item) else { return [(item, path)] }
            if excluded.contains(where: { $0.path == item.path }) { return [] }
            return files(below: item, prefix: path + "/", excluding: excluded)
        }
    }
    
    /// Views listen for this on the main thread
    private func notifyContentChanged() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .contentChanged, object: nil)
        }
    }
    
    // MARK: Entry Points
    
    /// Install content from an archive file, whatever it holds
    public func installContent(from archiveURL: URL, to workingDir: URL, overwrite: Bool = false) throws -> String {
        try install(from: archiveURL, to: workingDir, overwrite: overwrite).message
    }
    
    /// Install content from a folder, whatever it holds
    public func installContentFolder(from folderURL: URL, to workingDir: URL, overwrite: Bool = false) throws -> String {
        try install(from: folderURL, to: workingDir, overwrite: overwrite).message
    }
    
    /// Install a folder as one kind of content
    private func installOne(_ kind: InstalledItem.Kind, from source: URL, to workingDir: URL, overwrite: Bool) throws -> String {
        let content = FoundContent(kind: kind, folder: source, name: source.lastPathComponent)
        if !overwrite, let duplicate = duplicateName(of: content, in: workingDir) {
            throw IkemenError.duplicateContent(duplicate)
        }
        let report = InstallReport(items: try install(content, to: workingDir))
        notifyContentChanged()
        return report.message
    }
    
    /// Install a screenpack from a folder (copy to data/ directory)
    public func installScreenpack(from source: URL, to workingDir: URL, overwrite: Bool = false) throws -> String {
        try installOne(.screenpack, from: source, to: workingDir, overwrite: overwrite)
    }
    
    /// Install a character from a folder
    public func installCharacter(from source: URL, to workingDir: URL, overwrite: Bool = false) throws -> String {
        try installOne(.character, from: source, to: workingDir, overwrite: overwrite)
    }
    
    /// Install the stages in a folder
    public func installStage(from source: URL, to workingDir: URL, overwrite: Bool = false) throws -> String {
        try installOne(.stage, from: source, to: workingDir, overwrite: overwrite)
    }
    
    // MARK: - Screenpack Installation
    
    private func screenpackName(of content: FoundContent) -> String {
        let info = DEFParser.parse(url: content.folder.appendingPathComponent("system.def"))
        let name = info?.value(for: "name", inSection: "info") ?? info?.name ?? ""
        return name.isEmpty ? content.name : name
    }
    
    private func installScreenpack(_ content: FoundContent, to workingDir: URL) throws -> InstalledItem {
        let destination = workingDir.appendingPathComponent("data/\(content.name)")
        let isUpdate = fileManager.fileExists(atPath: destination.path)
        let name = screenpackName(of: content)
        
        try FileTrash.install(content.folder, at: destination)
        
        // Redirect screenpack to use the global select.def instead of its own
        redirectScreenpackToGlobalSelectDef(screenpackPath: destination)
        return InstalledItem(kind: .screenpack, name: name, entry: content.name, isUpdate: isUpdate)
    }
    
    /// Modify a screenpack's system.def to use the global select.def
    /// This ensures all screenpacks share the same character roster
    public func redirectScreenpackToGlobalSelectDef(screenpackPath: URL) {
        let systemDef = screenpackPath.appendingPathComponent("system.def")
        guard var config = try? GameConfigFile(contentsOf: systemDef),
              config.value("select", in: "Files")?.lowercased() == "select.def" else { return }
        do {
            try config.set("select", to: "../select.def", in: "Files")
            try config.write(to: systemDef)
            Self.logger.info("Redirected screenpack to global select.def: \(screenpackPath.lastPathComponent)")
        } catch {
            Self.logger.error("Failed to write screenpack redirect: \(error.localizedDescription)")
        }
    }
    
    /// Redirect all installed screenpacks to use the global select.def
    /// Call this to fix existing screenpacks that have their own select.def
    public func redirectAllScreenpacksToGlobalSelectDef(in workingDir: URL) -> Int {
        let dataDir = workingDir.appendingPathComponent("data")
        var fixedCount = 0
        
        guard let contents = try? fileManager.contentsOfDirectory(at: dataDir, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return 0
        }
        
        for item in contents {
            var isDir: ObjCBool = false
            if fileManager.fileExists(atPath: item.path, isDirectory: &isDir), isDir.boolValue {
                let systemDefPath = item.appendingPathComponent("system.def")
                if fileManager.fileExists(atPath: systemDefPath.path) {
                    // Check if this screenpack has its own select.def that might be in use
                    let screenpackSelectDef = item.appendingPathComponent("select.def")
                    if fileManager.fileExists(atPath: screenpackSelectDef.path) {
                        redirectScreenpackToGlobalSelectDef(screenpackPath: item)
                        fixedCount += 1
                    }
                }
            }
        }
        
        return fixedCount
    }
    
    /// Sync characters from the chars/ folder to a screenpack's select.def
    @available(*, deprecated, message: "Use redirectScreenpackToGlobalSelectDef instead")
    public func syncCharactersToScreenpack(selectDefPath: URL, workingDir: URL) {
        let charsDir = workingDir.appendingPathComponent("chars")
        
        guard let charFolders = try? fileManager.contentsOfDirectory(at: charsDir, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return
        }
        
        for charFolder in charFolders {
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: charFolder.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            
            let charName = charFolder.lastPathComponent
            
            // Skip hidden folders
            if charName.hasPrefix(".") { continue }
            
            // Find the def entry for this character
            let defEntry = findCharacterDefEntry(charName: charName, in: charFolder)
            do {
                try SelectDefManager.shared.addCharacterToSelectDefFile(defEntry, selectDefPath: selectDefPath)
            } catch {
                Self.logger.warning("Failed to sync character \(charName) to screenpack select.def: \(error.localizedDescription)")
            }
        }
    }
    
    /// Sync all characters to all screenpack select.def files
    @available(*, deprecated, message: "Use redirectAllScreenpacksToGlobalSelectDef instead")
    public func syncAllScreenpacks(in workingDir: URL) -> Int {
        let dataDir = workingDir.appendingPathComponent("data")
        var syncedCount = 0
        
        guard let contents = try? fileManager.contentsOfDirectory(at: dataDir, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return 0
        }
        
        for item in contents {
            var isDir: ObjCBool = false
            if fileManager.fileExists(atPath: item.path, isDirectory: &isDir), isDir.boolValue {
                let screenpackDir = item
                let systemDef = screenpackDir.appendingPathComponent("system.def")
                if fileManager.fileExists(atPath: systemDef.path) {
                    redirectScreenpackToGlobalSelectDef(screenpackPath: screenpackDir)
                    syncedCount += 1
                }
            }
        }
        
        Self.logger.info("Redirected \(syncedCount) screenpack(s) to global select.def")
        return syncedCount
    }
    
    // MARK: - Lifebar Installation
    
    /// Where lifebars go. A screenpack or other folder of the same name is never replaced.
    private func lifebarsTarget(for content: FoundContent, in workingDir: URL) -> (url: URL, isUpdate: Bool) {
        let data = workingDir.appendingPathComponent("data")
        let baseName = FolderSanitizer.shared.sanitizeFolderName(content.name)
        for name in [baseName, baseName + "_Lifebars"] {
            let url = data.appendingPathComponent(name)
            guard fileManager.fileExists(atPath: url.path) else { return (url, false) }
            let defs = visibleItems(in: url).filter { $0.pathExtension.lowercased() == "def" }
            if defs.contains(where: DEFParser.isLifebarDefFile),
               !defs.contains(where: { $0.lastPathComponent.lowercased() == "system.def" }) {
                return (url, true)
            }
        }
        return (freeURL(for: baseName + "_Lifebars", in: data), false)
    }
    
    private func installLifebars(_ content: FoundContent, to workingDir: URL) throws -> InstalledItem {
        let target = lifebarsTarget(for: content, in: workingDir)
        try FileTrash.install(content.folder, at: target.url)
        return InstalledItem(kind: .lifebars, name: content.name, entry: target.url.lastPathComponent, isUpdate: target.isUpdate)
    }
    
    /// First of name_2, name_3, ... that doesn't exist yet
    private func freeURL(for name: String, in folder: URL) -> URL {
        var counter = 2
        while fileManager.fileExists(atPath: folder.appendingPathComponent("\(name)_\(counter)").path) { counter += 1 }
        return folder.appendingPathComponent("\(name)_\(counter)")
    }
    
    // MARK: - Character Installation
    
    /// Where a character goes, and whether that replaces the same character.
    /// A different character with the same folder name gets a number at the end.
    private func characterTarget(for content: FoundContent, in workingDir: URL) -> (url: URL, isUpdate: Bool, displayName: String, originalName: String) {
        let chars = workingDir.appendingPathComponent("chars")
        let mainDef = DEFParser.mainCharacterDef(in: content.folder)
        
        // Use DEF filename as the folder name (standard convention)
        let originalName = mainDef?.deletingPathExtension().lastPathComponent ?? content.name
        let displayName = mainDef.flatMap { DEFParser.parse(url: $0)?.name } ?? content.name
        let folderName = FolderSanitizer.shared.sanitizeFolderName(originalName)
        
        var url = chars.appendingPathComponent(folderName)
        var counter = 2
        while fileManager.fileExists(atPath: url.path) {
            if let existing = DEFParser.mainCharacterDef(in: url) {
                let existingName = DEFParser.parse(url: existing)?.name ?? url.lastPathComponent
                if existingName.lowercased() == displayName.lowercased() {
                    return (url, true, displayName, originalName)
                }
            }
            url = chars.appendingPathComponent("\(folderName)_\(counter)")
            counter += 1
        }
        return (url, false, displayName, originalName)
    }
    
    private func installCharacter(_ content: FoundContent, to workingDir: URL) throws -> InstalledItem {
        let target = characterTarget(for: content, in: workingDir)
        let folderName = target.url.lastPathComponent
        
        try FileTrash.install(content.folder, at: target.url)
        ImageCache.shared.clearCharacter(folderName)
        
        // Add to select.def, or keep the existing entry working if the .def was renamed
        let entry = findCharacterDefEntry(charName: folderName, in: target.url)
        if target.isUpdate {
            SelectDefManager.shared.repairCharacterEntry(folder: folderName, entry: entry, in: workingDir)
        } else {
            try SelectDefManager.shared.addCharacterToSelectDef(entry, in: workingDir)
        }
        
        if let defFile = DEFParser.mainCharacterDef(in: target.url) {
            do {
                try MetadataStore.shared.indexCharacter(CharacterInfo(directory: target.url, defFile: defFile))
            } catch {
                Self.logger.warning("Failed to index character metadata: \(error.localizedDescription)")
            }
        }
        
        var warnings = ContentValidator.shared.validateCharacter(folder: target.url).issues
            .filter { $0.severity == .error }.map(\.message)
        warnings += validateCharacterPortrait(in: target.url)
        if folderName.lowercased() != target.originalName.lowercased() {
            warnings.append("Renamed from '\(target.originalName)'")
        }
        return InstalledItem(kind: .character, name: target.displayName, entry: folderName, isUpdate: target.isUpdate, warnings: warnings)
    }
    
    /// Find the correct select.def entry for a character
    /// IKEMEN GO expects either:
    /// - Just folder name (e.g., "kfm") if folder/folder.def exists with exact case match
    /// - Explicit path (e.g., "Bbhood/BBHood.def") if the def filename differs from folder name
    /// NOTE: Skips storyboard .def files (intros/endings with [SceneDef])
    public func findCharacterDefEntry(charName: String, in charPath: URL) -> String {
        let anyDef = visibleItems(in: charPath).first { $0.pathExtension.lowercased() == "def" }
        guard let def = DEFParser.mainCharacterDef(in: charPath) ?? anyDef else { return charName }
        return def.lastPathComponent == "\(charName).def" ? charName : "\(charName)/\(def.lastPathComponent)"
    }
    
    // MARK: - Stage Installation
    
    private struct StageFile {
        enum Action {
            case copy, replace, skip
        }
        let source: URL
        let destination: URL
        /// Path below stages/
        let path: String
        let action: Action
    }
    
    /// Files that only describe a stage. Every download has a readme, so theirs never replace another.
    private static let documentExtensions: Set<String> = ["txt", "md", "htm", "html", "rtf", "doc", "docx", "pdf", "url", "nfo", "jpg", "jpeg", "png", "gif", "bmp"]
    
    /// Plan where a stage folder's files go.
    ///
    /// Names stay as they are: a .def refers to its files by exact name, so renaming them
    /// would crash the game. Only commas in .def names go, because they separate options in select.def.
    private func stageFiles(for content: FoundContent, in workingDir: URL) -> [StageFile] {
        let files = files(below: content.folder, excluding: content.excluded)
        let prefix = needsOwnFolder(content, files: files) ? content.folder.lastPathComponent + "/" : ""
        
        return files.map { file in
            var path = prefix + file.path
            let ext = file.url.pathExtension.lowercased()
            if ext == "def" { path = path.replacingOccurrences(of: ",", with: "_") }
            let destination = workingDir.appendingPathComponent("stages/\(path)")
            
            let action: StageFile.Action
            if !fileManager.fileExists(atPath: destination.path) {
                action = .copy
            } else if Self.documentExtensions.contains(ext)
                        || fileManager.contentsEqual(atPath: file.url.path, andPath: destination.path) {
                action = .skip
            } else {
                action = .replace
            }
            return StageFile(source: file.url, destination: destination, path: path, action: action)
        }
    }
    
    /// Whether the stage refers to its files as stages/<folder>/..., so the folder has to stay
    private func needsOwnFolder(_ content: FoundContent, files: [(url: URL, path: String)]) -> Bool {
        let marker = "stages/\(content.folder.lastPathComponent.lowercased())/"
        return files.contains { file in
            guard file.url.pathExtension.lowercased() == "def",
                  let text = DEFParser.readFileContent(from: file.url) else { return false }
            return text.lowercased().replacingOccurrences(of: "\\", with: "/").contains(marker)
        }
    }
    
    private func installStages(_ content: FoundContent, to workingDir: URL) throws -> [InstalledItem] {
        let files = stageFiles(for: content, in: workingDir)
        for file in files where file.action != .skip {
            try FileTrash.install(file.source, at: file.destination)
        }
        
        var items: [InstalledItem] = []
        for file in files where file.source.pathExtension.lowercased() == "def" && DEFParser.isValidStageDefFile(file.destination) {
            let entry = (file.path as NSString).deletingPathExtension
            ImageCache.shared.clearStage(file.destination.deletingPathExtension().lastPathComponent)
            do {
                try MetadataStore.shared.indexStage(StageInfo(defFile: file.destination))
            } catch {
                Self.logger.warning("Failed to index stage metadata: \(error.localizedDescription)")
            }
            try SelectDefManager.shared.addStageToSelectDef(entry, in: workingDir)
            
            let warnings = ContentValidator.shared.validateStage(defFile: file.destination).issues
                .filter { $0.severity == .error }.map(\.message)
            items.append(InstalledItem(kind: .stage, name: file.destination.deletingPathExtension().lastPathComponent,
                                       entry: entry, isUpdate: file.action == .replace, warnings: warnings))
        }
        guard !items.isEmpty else {
            throw IkemenError.invalidContent("No stage was found in \(content.name)")
        }
        return items
    }
    
    // MARK: - Validation
    
    /// Validate character portrait and return any warnings
    public func validateCharacterPortrait(in charPath: URL) -> [String] {
        var warnings: [String] = []
        
        guard let contents = try? fileManager.contentsOfDirectory(at: charPath, includingPropertiesForKeys: nil) else {
            return warnings
        }
        
        let sffFiles = contents.filter { $0.pathExtension.lowercased() == "sff" }
        
        guard let sffFile = sffFiles.first else {
            warnings.append("No sprite file found")
            return warnings
        }
        
        if let portraitInfo = checkSFFPortraitDimensions(sffFile) {
            if portraitInfo.width > 200 || portraitInfo.height > 200 {
                warnings.append("Large portrait (\(portraitInfo.width)x\(portraitInfo.height))")
            } else if portraitInfo.width == 0 || portraitInfo.height == 0 {
                warnings.append("Missing portrait sprite")
            }
        }
        
        return warnings
    }
    
    /// Check SFF file for portrait sprite dimensions
    private func checkSFFPortraitDimensions(_ sffURL: URL) -> (width: Int, height: Int)? {
        guard let data = try? Data(contentsOf: sffURL) else { return nil }
        guard data.count > 32 else { return nil }
        
        let signature = String(data: data[0..<12], encoding: .ascii) ?? ""
        
        if signature.hasPrefix("ElecbyteSpr") {
            return parseSFFv1PortraitDimensions(data)
        }
        
        return nil
    }
    
    /// Parse SFF v1 to find portrait sprite dimensions
    private func parseSFFv1PortraitDimensions(_ data: Data) -> (width: Int, height: Int)? {
        guard data.count > 32 else { return nil }
        
        func readUInt16(at offset: Int) -> UInt16 {
            guard offset + 1 < data.count else { return 0 }
            return UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
        }
        
        func readUInt32(at offset: Int) -> UInt32 {
            guard offset + 3 < data.count else { return 0 }
            return UInt32(data[offset]) |
                   (UInt32(data[offset + 1]) << 8) |
                   (UInt32(data[offset + 2]) << 16) |
                   (UInt32(data[offset + 3]) << 24)
        }
        
        let numImages = readUInt32(at: 20)
        let firstSubfileOffset = readUInt32(at: 24)
        
        guard numImages > 0, firstSubfileOffset < data.count else { return nil }
        
        var offset = Int(firstSubfileOffset)
        
        for _ in 0..<min(Int(numImages), 1000) {
            guard offset + 20 <= data.count else { break }
            
            let nextOffset = readUInt32(at: offset)
            let groupNum = readUInt16(at: offset + 12)
            let imageNum = readUInt16(at: offset + 14)
            
            if groupNum == 9000 && imageNum == 0 {
                let pcxOffset = offset + 32
                if pcxOffset + 12 <= data.count {
                    let xmin = readUInt16(at: pcxOffset + 4)
                    let ymin = readUInt16(at: pcxOffset + 6)
                    let xmax = readUInt16(at: pcxOffset + 8)
                    let ymax = readUInt16(at: pcxOffset + 10)
                    
                    let width = Int(xmax) - Int(xmin) + 1
                    let height = Int(ymax) - Int(ymin) + 1
                    
                    if width > 0 && height > 0 && width < 2000 && height < 2000 {
                        return (width, height)
                    }
                }
            }
            
            if nextOffset == 0 || nextOffset <= offset { break }
            offset = Int(nextOffset)
        }
        
        return nil
    }
}
