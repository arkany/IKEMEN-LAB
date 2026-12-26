import Foundation

/// Swaps data/select.def between the main roster and rosters generated for collections.
///
/// The main roster is the user's own file. While a collection is active it is set
/// aside unchanged, and it is put back when the main roster becomes active again.
enum RosterSwitcher {
    
    static let backupPrefix = "select.def.backup."
    
    private static func selectDef(in ikemenPath: URL) -> URL {
        ikemenPath.appendingPathComponent("data/select.def")
    }
    
    /// Where the main roster waits while a collection is active
    private static func savedMainRoster(in ikemenPath: URL) -> URL {
        ikemenPath.appendingPathComponent("data/select.def.main")
    }
    
    /// The file that holds the main roster right now
    static func mainRoster(in ikemenPath: URL) -> URL {
        let saved = savedMainRoster(in: ikemenPath)
        return FileManager.default.fileExists(atPath: saved.path) ? saved : selectDef(in: ikemenPath)
    }
    
    /// Whether a collection's roster stands in for the main one
    static func isMainRosterSetAside(in ikemenPath: URL) -> Bool {
        FileManager.default.fileExists(atPath: savedMainRoster(in: ikemenPath).path)
    }
    
    // MARK: - Switching
    
    /// Make a collection's roster the one the game uses.
    /// - Parameter mainName: Name of the default collection, which earlier versions wrote into the main roster
    static func activate(_ collection: Collection, in ikemenPath: URL, mainName: String) throws {
        let fileManager = FileManager.default
        let current = selectDef(in: ikemenPath)
        let saved = savedMainRoster(in: ikemenPath)
        let hasCurrent = fileManager.fileExists(atPath: current.path)
        let isMain = hasCurrent && isMainRoster(current, mainName: mainName)
        
        if collection.isDefault {
            if fileManager.fileExists(atPath: saved.path) {
                if hasCurrent { _ = SelectDefGenerator.createBackup(of: current) }
                try Data(contentsOf: saved).write(to: current, options: .atomic)
                try fileManager.removeItem(at: saved)
                return
            }
            if isMain { return }
        } else if isMain, !fileManager.fileExists(atPath: saved.path) {
            try fileManager.copyItem(at: current, to: saved)
        }
        
        _ = try SelectDefGenerator.writeSelectDef(for: collection, ikemenPath: ikemenPath).get()
    }
    
    private static func isMainRoster(_ url: URL, mainName: String) -> Bool {
        guard let name = collectionName(in: url) else { return true }
        return name == mainName
    }
    
    /// Name of the collection a file was generated for, or nil if the app didn't generate it
    private static func collectionName(in url: URL) -> String? {
        guard let document = try? SelectDefDocument(contentsOf: url) else { return nil }
        let header = document.text.components(separatedBy: .newlines).prefix(4)
        guard header.contains(SelectDefGenerator.generatedMarker) else { return nil }
        return header.first { $0.hasPrefix(SelectDefGenerator.collectionMarker) }
            .map { String($0.dropFirst(SelectDefGenerator.collectionMarker.count)) }
    }
    
    // MARK: - Backups
    
    struct Backup {
        let url: URL
        let date: Date
        /// Collection the roster was generated for, if any
        let collectionName: String?
        let characterCount: Int
    }
    
    /// Backup files in a data folder, newest first
    static func backupFiles(in dataFolder: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dataFolder, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.lastPathComponent.hasPrefix(backupPrefix) }
            .sorted { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedDescending }
    }
    
    /// Backups that differ from the one before them, newest first
    static func backups(in ikemenPath: URL, limit: Int = 50) -> [Backup] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        
        var result: [Backup] = []
        var previousRoster: String?
        for url in backupFiles(in: ikemenPath.appendingPathComponent("data")) {
            let stamp = url.lastPathComponent.dropFirst(backupPrefix.count).prefix(15)
            guard let date = formatter.date(from: String(stamp)),
                  let document = try? SelectDefDocument(contentsOf: url) else { continue }
            
            // Generated files differ only in their timestamp when nothing changed
            let roster = document.text.components(separatedBy: .newlines)
                .filter { !$0.hasPrefix("; Generated: ") }
                .joined(separator: "\n")
            guard roster != previousRoster else { continue }
            previousRoster = roster
            
            result.append(Backup(
                url: url,
                date: date,
                collectionName: collectionName(in: url),
                characterCount: document.entries(in: SelectDefDocument.charactersSection).filter { !$0.isDisabled }.count
            ))
            if result.count == limit { break }
        }
        return result
    }
    
    /// Put a backup back as the main roster. The files it replaces are backed up first.
    static func restore(_ backup: Backup, in ikemenPath: URL) throws {
        let fileManager = FileManager.default
        let current = selectDef(in: ikemenPath)
        let saved = savedMainRoster(in: ikemenPath)
        
        // Read first: making backups can't disturb this one, but a failed read must stop here
        var data = try Data(contentsOf: backup.url)
        if backup.collectionName != nil, let end = data.firstRange(of: Data("[".utf8))?.lowerBound {
            // Without the generated header, the file counts as the user's own roster
            data = data.subdata(in: end..<data.endIndex)
        }
        
        for file in [current, saved] where fileManager.fileExists(atPath: file.path) {
            guard SelectDefGenerator.createBackup(of: file) != nil else {
                throw IkemenError.fileWriteFailed(file, "The current roster could not be backed up")
            }
        }
        try data.write(to: current, options: .atomic)
        if fileManager.fileExists(atPath: saved.path) {
            try fileManager.removeItem(at: saved)
        }
    }
}
