import Foundation
import AppKit

// MARK: - Debug Logging

/// File-scoped debug logger; compiled out of release builds.
private func dlog(_ msg: @autoclosure () -> String) {
    #if DEBUG
    print(msg())
    #endif
}

// MARK: - Fullgame Import Types

/// Result of scanning a folder for fullgame content
struct FullgameManifest {
    let sourceURL: URL
    let sourceFolderName: String
    
    // Discovered content
    var characters: [CharacterEntry] = []
    var stages: [StageEntry] = []
    var screenpack: ScreenpackEntry?
    var fonts: [URL] = []
    var sounds: [URL] = []
    
    /// Whether this looks like a fullgame package (has multiple content types)
    var isFullgame: Bool {
        let hasChars = !characters.isEmpty
        let hasStages = !stages.isEmpty
        let hasScreenpack = screenpack != nil
        // Consider it a fullgame if it has at least 2 content types
        let contentTypes = [hasChars, hasStages, hasScreenpack].filter { $0 }.count
        return contentTypes >= 2
    }
    
    /// Best name for the collection (screenpack name > folder name)
    var suggestedCollectionName: String {
        if let screenpackName = screenpack?.displayName, !screenpackName.isEmpty {
            return screenpackName
        }
        return CollectionNameResolver.deriveNameFromFolder(sourceFolderName)
    }
    
    struct CharacterEntry {
        let folderURL: URL
        let folderName: String
        let defFile: String?
    }
    
    struct StageEntry {
        let url: URL
        let name: String
        let isLooseFile: Bool  // True if .def is not in a subfolder
    }
    
    struct ScreenpackEntry {
        let url: URL
        let displayName: String
    }
}

/// Result of a fullgame import operation
struct FullgameImportResult {
    var charactersInstalled: [String] = []
    var charactersFailed: [(name: String, error: String)] = []
    var stagesInstalled: [String] = []
    var stagesFailed: [(name: String, error: String)] = []
    var screenpackInstalled: String?
    var screenpackFailed: String?
    var fontsInstalled: [String] = []       // Font filenames installed
    var soundsInstalled: [String] = []      // Sound filenames installed
    var collectionCreated: Collection?
    
    var totalInstalled: Int {
        charactersInstalled.count + stagesInstalled.count + (screenpackInstalled != nil ? 1 : 0)
    }
    
    var totalFailed: Int {
        charactersFailed.count + stagesFailed.count + (screenpackFailed != nil ? 1 : 0)
    }
    
    var summary: String {
        var parts: [String] = []
        if !charactersInstalled.isEmpty {
            parts.append("\(charactersInstalled.count) character\(charactersInstalled.count == 1 ? "" : "s")")
        }
        if !stagesInstalled.isEmpty {
            parts.append("\(stagesInstalled.count) stage\(stagesInstalled.count == 1 ? "" : "s")")
        }
        if screenpackInstalled != nil {
            parts.append("1 screenpack")
        }
        if !fontsInstalled.isEmpty {
            parts.append("\(fontsInstalled.count) font\(fontsInstalled.count == 1 ? "" : "s")")
        }
        if !soundsInstalled.isEmpty {
            parts.append("\(soundsInstalled.count) sound file\(soundsInstalled.count == 1 ? "" : "s")")
        }
        return parts.joined(separator: ", ")
    }
}

/// Duplicate handling choice for batch imports
enum DuplicateAction: Equatable {
    case ask           // Ask for each item
    case overwrite     // Overwrite this and optionally remaining
    case skip          // Skip this and optionally remaining
    case overwriteAll  // Overwrite all remaining without asking
    case skipAll       // Skip all remaining without asking
}

// MARK: - Fullgame Importer

/// Service for detecting and importing complete MUGEN/IKEMEN fullgame packages
final class FullgameImporter {
    
    static let shared = FullgameImporter()
    
    private let fileManager = FileManager.default
    
    private init() {}
    
    // MARK: - Scanning
    
    /// Find a complete game in a folder, or one level down next to a readme
    func findFullgame(in folder: URL) -> FullgameManifest? {
        let subfolders = (try? fileManager.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        for candidate in [folder] + subfolders {
            let manifest = scanFullgamePackage(at: candidate)
            if manifest.isFullgame { return manifest }
        }
        return nil
    }
    
    /// Scan a folder to detect fullgame content
    func scanFullgamePackage(at url: URL) -> FullgameManifest {
        var manifest = FullgameManifest(sourceURL: url, sourceFolderName: url.lastPathComponent)
        
        dlog("[FullgameImporter] Scanning: \(url.path)")
        
        // Scan for characters (chars/ subfolder)
        let charsDir = url.appendingPathComponent("chars")
        dlog("[FullgameImporter] Checking chars at: \(charsDir.path), exists: \(fileManager.fileExists(atPath: charsDir.path))")
        if fileManager.fileExists(atPath: charsDir.path) {
            manifest.characters = scanCharactersFolder(charsDir)
            dlog("[FullgameImporter] Found \(manifest.characters.count) characters: \(manifest.characters.map { $0.folderName })")
        }
        
        // Scan for stages (stages/ subfolder)
        let stagesDir = url.appendingPathComponent("stages")
        if fileManager.fileExists(atPath: stagesDir.path) {
            manifest.stages = scanStagesFolder(stagesDir)
        }
        
        // Scan for screenpack (data/ subfolder with system.def)
        let dataDir = url.appendingPathComponent("data")
        if fileManager.fileExists(atPath: dataDir.path) {
            manifest.screenpack = scanDataFolder(dataDir)
        }
        
        // Scan for fonts (font/ subfolder)
        let fontDir = url.appendingPathComponent("font")
        if fileManager.fileExists(atPath: fontDir.path) {
            manifest.fonts = scanFontsFolder(fontDir)
        }
        
        // Scan for sounds (sound/ subfolder)
        let soundDir = url.appendingPathComponent("sound")
        if fileManager.fileExists(atPath: soundDir.path) {
            manifest.sounds = scanSoundsFolder(soundDir)
        }
        
        return manifest
    }
    
    private func scanCharactersFolder(_ url: URL) -> [FullgameManifest.CharacterEntry] {
        ContentInstaller.shared.findContent(in: url)
            .filter { $0.kind == .character }
            .map {
                FullgameManifest.CharacterEntry(
                    folderURL: $0.folder,
                    folderName: $0.folder.lastPathComponent,
                    defFile: DEFParser.mainCharacterDef(in: $0.folder)?.lastPathComponent
                )
            }
    }
    
    private func scanStagesFolder(_ url: URL) -> [FullgameManifest.StageEntry] {
        var entries: [FullgameManifest.StageEntry] = []
        
        guard let contents = try? fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return entries
        }
        
        for item in contents where !item.lastPathComponent.hasPrefix(".") {
            var isDirectory: ObjCBool = false
            fileManager.fileExists(atPath: item.path, isDirectory: &isDirectory)
            
            if isDirectory.boolValue {
                // Stage in subfolder (standard structure)
                let folderContents = (try? fileManager.contentsOfDirectory(at: item, includingPropertiesForKeys: nil)) ?? []
                if folderContents.contains(where: { $0.pathExtension.lowercased() == "def" && DEFParser.isValidStageDefFile($0) }) {
                    entries.append(FullgameManifest.StageEntry(
                        url: item,
                        name: item.lastPathComponent,
                        isLooseFile: false
                    ))
                }
            } else if item.pathExtension.lowercased() == "def", DEFParser.isValidStageDefFile(item) {
                // Loose .def file (needs restructuring)
                entries.append(FullgameManifest.StageEntry(
                    url: item,
                    name: item.deletingPathExtension().lastPathComponent,
                    isLooseFile: true
                ))
            }
        }
        
        return entries
    }
    
    private func scanDataFolder(_ url: URL) -> FullgameManifest.ScreenpackEntry? {
        let systemDef = url.appendingPathComponent("system.def")
        guard fileManager.fileExists(atPath: systemDef.path) else {
            return nil
        }
        
        // Parse system.def to get the screenpack name
        var displayName = url.deletingLastPathComponent().lastPathComponent // Fallback to parent folder name
        
        if let parsed = DEFParser.parse(url: systemDef) {
            if let name = parsed.name ?? parsed.value(for: "name", inSection: "info") {
                displayName = name
            }
        }
        
        return FullgameManifest.ScreenpackEntry(url: url, displayName: displayName)
    }
    
    private func scanFontsFolder(_ url: URL) -> [URL] {
        guard let contents = try? fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) else {
            return []
        }
        // Newer fonts are a .def with an .sff or a TrueType file
        let fontExtensions = ["fnt", "def", "sff", "ttf", "otf"]
        return contents.filter { fontExtensions.contains($0.pathExtension.lowercased()) }
    }
    
    private func scanSoundsFolder(_ url: URL) -> [URL] {
        guard let contents = try? fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) else {
            return []
        }
        let audioExtensions = ["mp3", "ogg", "wav", "flac"]
        return contents.filter { audioExtensions.contains($0.pathExtension.lowercased()) }
    }
    
    // MARK: - Installation
    
    /// Install a fullgame package with per-item duplicate handling
    /// - Parameters:
    ///   - manifest: The scanned fullgame manifest
    ///   - workingDir: The IKEMEN GO working directory
    ///   - duplicateHandler: Callback to ask user about duplicates. Returns the action to take.
    /// - Returns: The import result with installed/failed items
    func installFullgame(
        manifest: FullgameManifest,
        to workingDir: URL,
        duplicateHandler: @escaping (String, String) -> DuplicateAction  // (itemName, itemType) -> action
    ) throws -> FullgameImportResult {
        var result = FullgameImportResult()
        var currentAction: DuplicateAction = .ask
        
        dlog("[FullgameImporter] Starting installation to: \(workingDir.path)")
        dlog("[FullgameImporter] Found \(manifest.characters.count) characters, \(manifest.stages.count) stages")
        
        /// Install one item, asking first if it would replace something.
        /// Returns nil if the user skipped it.
        func install(_ content: ContentInstaller.FoundContent, type: String) throws -> [InstalledItem]? {
            if let duplicate = ContentInstaller.shared.duplicateName(of: content, in: workingDir) {
                var action = currentAction
                if action == .ask {
                    action = duplicateHandler(duplicate, type)
                    if action == .overwriteAll || action == .skipAll { currentAction = action }
                }
                guard action == .overwrite || action == .overwriteAll else { return nil }
            }
            return try ContentInstaller.shared.install(content, to: workingDir)
        }
        
        // 1. Install characters
        for character in manifest.characters {
            do {
                let content = ContentInstaller.FoundContent(kind: .character, folder: character.folderURL, name: character.folderName)
                for item in try install(content, type: "character") ?? [] {
                    result.charactersInstalled.append(item.entry)
                }
            } catch {
                dlog("[FullgameImporter] Character failed: \(error.localizedDescription)")
                result.charactersFailed.append((character.folderName, error.localizedDescription))
            }
        }
        
        // 2. Install stages
        for stage in manifest.stages {
            do {
                let folder = stage.isLooseFile ? try collectLooseStage(stage, from: manifest.sourceURL) : stage.url
                defer {
                    if stage.isLooseFile { try? fileManager.removeItem(at: folder.deletingLastPathComponent()) }
                }
                let content = ContentInstaller.FoundContent(kind: .stage, folder: folder, name: stage.name)
                for item in try install(content, type: "stage") ?? [] {
                    result.stagesInstalled.append(item.entry)
                }
            } catch {
                dlog("[FullgameImporter] Stage failed: \(error.localizedDescription)")
                result.stagesFailed.append((stage.name, error.localizedDescription))
            }
        }
        
        // 3. Install screenpack, in a folder named after the collection
        let screenpackFolder = CollectionNameResolver.sanitizeForFolder(manifest.suggestedCollectionName)
        if let screenpack = manifest.screenpack {
            do {
                let content = ContentInstaller.FoundContent(kind: .screenpack, folder: screenpack.url, name: screenpackFolder)
                if try install(content, type: "screenpack") != nil {
                    result.screenpackInstalled = screenpack.displayName
                }
            } catch {
                dlog("[FullgameImporter] Screenpack failed: \(error.localizedDescription)")
                result.screenpackFailed = error.localizedDescription
            }
        }
        // A skipped screenpack is already there, so the collection can still use it
        let hasScreenpack = manifest.screenpack != nil
            && fileManager.fileExists(atPath: workingDir.appendingPathComponent("data/\(screenpackFolder)/system.def").path)
        
        // 4. Install fonts
        result.fontsInstalled = installFonts(manifest.fonts, to: workingDir)
        dlog("[FullgameImporter] Fonts installed: \(result.fontsInstalled.count) - \(result.fontsInstalled)")
        
        // 5. Install sounds
        result.soundsInstalled = installSounds(manifest.sounds, to: workingDir)
        dlog("[FullgameImporter] Sounds installed: \(result.soundsInstalled.count) - \(result.soundsInstalled)")
        
        // 6. Create collection
        dlog("[FullgameImporter] Total installed: \(result.totalInstalled)")
        if result.totalInstalled > 0 {
            dlog("[FullgameImporter] Creating collection with \(result.charactersInstalled.count) chars, \(result.stagesInstalled.count) stages")
            let collection = createCollectionFromResult(
                result: result,
                name: manifest.suggestedCollectionName,
                screenpackPath: hasScreenpack ? "data/\(screenpackFolder)" : nil
            )
            result.collectionCreated = collection
            dlog("[FullgameImporter] Collection created: \(collection.name)")
        }
        
        return result
    }
    
    /// Gather a loose stage .def and the files it uses into a folder of its own.
    /// Stages in a stages/ folder share it, so everything else there belongs to other stages.
    private func collectLooseStage(_ stage: FullgameManifest.StageEntry, from sourceURL: URL) throws -> URL {
        let stagesDir = stage.url.deletingLastPathComponent()
        let folder = fileManager.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent(stage.name)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        try fileManager.copyItem(at: stage.url, to: folder.appendingPathComponent(stage.url.lastPathComponent))
        
        let def = DEFParser.parse(url: stage.url)
        let references = [
            def?.value(for: "spr", inSection: "bgdef") ?? def?.value(for: "spr"),
            def?.value(for: "bgmusic", inSection: "music") ?? def?.value(for: "bgmusic"),
            def?.value(for: "model", inSection: "bgdef")
        ]
        let stagesPath = stagesDir.resolvingSymlinksInPath().path + "/"
        for reference in references.compactMap({ $0 }) where !reference.isEmpty {
            guard let file = DEFParser.resolve(reference, from: stage.url) else { continue }
            let path = file.resolvingSymlinksInPath().path
            // Music in sound/ is installed with the package's other sounds
            guard path.hasPrefix(stagesPath) else { continue }
            let destination = folder.appendingPathComponent(String(path.dropFirst(stagesPath.count)))
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !fileManager.fileExists(atPath: destination.path) {
                try fileManager.copyItem(at: file, to: destination)
            }
        }
        return folder
    }
    
    private func installFonts(_ fonts: [URL], to workingDir: URL) -> [String] {
        let fontDir = workingDir.appendingPathComponent("font")
        
        // Create font directory if needed
        try? fileManager.createDirectory(at: fontDir, withIntermediateDirectories: true)
        
        var installed: [String] = []
        for fontURL in fonts {
            let filename = fontURL.lastPathComponent
            let destPath = fontDir.appendingPathComponent(filename)
            do {
                // Only install if no conflicting file exists
                if !fileManager.fileExists(atPath: destPath.path) {
                    try fileManager.copyItem(at: fontURL, to: destPath)
                    installed.append(filename)
                }
            } catch {
                // Continue on font install failure
            }
        }
        return installed
    }
    
    private func installSounds(_ sounds: [URL], to workingDir: URL) -> [String] {
        let soundDir = workingDir.appendingPathComponent("sound")
        
        // Create sound directory if needed
        try? fileManager.createDirectory(at: soundDir, withIntermediateDirectories: true)
        
        var installed: [String] = []
        for soundURL in sounds {
            let filename = soundURL.lastPathComponent
            let destPath = soundDir.appendingPathComponent(filename)
            do {
                // Only install if no conflicting file exists
                if !fileManager.fileExists(atPath: destPath.path) {
                    try fileManager.copyItem(at: soundURL, to: destPath)
                    installed.append(filename)
                }
            } catch {
                // Continue on sound install failure
            }
        }
        return installed
    }
    
    private func createCollectionFromResult(result: FullgameImportResult, name: String, screenpackPath: String?) -> Collection {
        var collection = CollectionStore.shared.createCollection(name: name, icon: "gamecontroller.fill")
        
        // Set screenpack, fonts, and sounds FIRST (before adding content, so update doesn't overwrite)
        if let path = screenpackPath {
            collection.screenpackPath = path
        }
        collection.fonts = result.fontsInstalled
        collection.sounds = result.soundsInstalled
        CollectionStore.shared.update(collection)
        
        // Add characters (these modify the collection in the store)
        for characterFolder in result.charactersInstalled {
            CollectionStore.shared.addCharacter(folder: characterFolder, def: nil, to: collection.id)
        }
        
        // Add stages
        for stageFolder in result.stagesInstalled {
            CollectionStore.shared.addStage(folder: stageFolder, to: collection.id)
        }
        
        // Return the updated collection from the store
        return CollectionStore.shared.collection(withId: collection.id) ?? collection
    }
}

// MARK: - Collection Name Resolver

/// Helper for deriving nice collection names from screenpacks and folders
enum CollectionNameResolver {
    
    /// Derive a display name from a folder name
    static func deriveNameFromFolder(_ folderName: String) -> String {
        var name = folderName
        
        // Remove common suffixes
        let suffixesToRemove = ["_v1", "_v2", "_v2a", "_v3", "_fullgame", "_full", "_complete", "_final"]
        for suffix in suffixesToRemove {
            if name.lowercased().hasSuffix(suffix) {
                name = String(name.dropLast(suffix.count))
            }
        }
        
        // Replace underscores and hyphens with spaces
        name = name.replacingOccurrences(of: "_", with: " ")
        name = name.replacingOccurrences(of: "-", with: " ")
        
        // Remove non-letter/number characters except spaces
        name = name.unicodeScalars.filter { scalar in
            CharacterSet.alphanumerics.contains(scalar) || scalar == " "
        }.map { String($0) }.joined()
        
        // Collapse multiple spaces
        while name.contains("  ") {
            name = name.replacingOccurrences(of: "  ", with: " ")
        }
        
        // Trim and title case
        name = name.trimmingCharacters(in: .whitespaces)
        name = name.localizedCapitalized
        
        // Handle empty result
        if name.isEmpty {
            name = "Imported Collection"
        }
        
        return name
    }
    
    /// Sanitize a name for use as a folder name
    static func sanitizeForFolder(_ name: String) -> String {
        var sanitized = name
        
        // Replace spaces with underscores
        sanitized = sanitized.replacingOccurrences(of: " ", with: "_")
        
        // Remove characters that aren't alphanumeric, underscore, or hyphen
        sanitized = sanitized.unicodeScalars.filter { scalar in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "_" || scalar == "-"
        }.map { String($0) }.joined()
        
        // Collapse multiple underscores
        while sanitized.contains("__") {
            sanitized = sanitized.replacingOccurrences(of: "__", with: "_")
        }
        
        // Trim leading/trailing underscores
        sanitized = sanitized.trimmingCharacters(in: CharacterSet(charactersIn: "_-"))
        
        if sanitized.isEmpty {
            sanitized = "imported_collection"
        }
        
        return sanitized
    }
}
