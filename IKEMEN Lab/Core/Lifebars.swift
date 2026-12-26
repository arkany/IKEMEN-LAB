import Foundation

// MARK: - Active Screenpack

/// Which screenpack the game loads, as set in save/config.ini
enum ActiveScreenpack {
    
    static let defaultPath = "data/system.def"
    
    private static func configFile(in root: URL) -> URL {
        root.appendingPathComponent("save/config.ini")
    }
    
    /// Path of the active system.def, relative to the game folder
    static func path(in root: URL) -> String {
        guard let config = try? GameConfigFile(contentsOf: configFile(in: root)),
              let motif = config.value("Motif", in: nil), !motif.isEmpty else { return defaultPath }
        let path = motif.replacingOccurrences(of: "\\", with: "/")
        return path.lowercased().hasSuffix(".def") ? path : path + "/system.def"
    }
    
    static func systemDef(in root: URL) -> URL {
        root.appendingPathComponent(path(in: root))
    }
    
    /// Make the game load another screenpack
    static func activate(_ path: String, in root: URL) throws {
        let path = path.lowercased().hasSuffix(".def") ? path : path + "/system.def"
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) else {
            throw IkemenError.contentNotFound(path)
        }
        
        let file = configFile(in: root)
        guard FileManager.default.fileExists(atPath: file.path) else {
            // The game already loads this one without any settings
            if path.lowercased() == defaultPath { return }
            throw IkemenError.contentNotFound("save/config.ini. Launch IKEMEN GO once so it creates its settings, then try again.")
        }
        var config = try GameConfigFile(contentsOf: file)
        try config.set("Motif", to: path, in: config.section(of: "Motif") ?? "Config")
        try config.write(to: file)
    }
}

// MARK: - Lifebars

/// A set of lifebars: a fight.def with its sprites, sounds and fonts
struct LifebarInfo: Identifiable, Hashable {
    /// Path of the .def, relative to the game folder (e.g. "data/Neon/fight.def")
    let path: String
    let defFile: URL
    let name: String
    let author: String
    let localcoord: String?
    
    var id: String { path }
    
    init(defFile: URL, path: String) {
        self.defFile = defFile
        self.path = path
        
        // Packs often keep them in a folder like "fonts", so go by the first one with a real name
        let partFolders = ["fight", "font", "fonts", "lifebar", "lifebars"]
        let folders = path.split(separator: "/").dropFirst().dropLast().map(String.init)
        let folderName = (folders.last { !partFolders.contains($0.lowercased()) } ?? folders.last ?? "Standard")
            .replacingOccurrences(of: "_", with: " ")
        let info = DEFParser.parse(url: defFile)
        
        // Most sets are edits of the stock one and keep its name, which tells nobody anything
        let genericNames = ["", "default", "fight", "lifebar", "lifebars", "standard"]
        let ownName = info?.value(for: "name", inSection: "info") ?? ""
        name = genericNames.contains(ownName.lowercased()) ? folderName : ownName
        author = info?.value(for: "author", inSection: "info") ?? ""
        localcoord = info?.value(for: "localcoord", inSection: "info")
            .map { $0.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ",", with: "x") }
    }
    
    /// Author, resolution and location for display
    var detail: String {
        [author, localcoord ?? "", path].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Finds lifebars in the game folder and switches between them.
///
/// The game takes its lifebars from the `fight` line of the active screenpack's
/// system.def. Switching changes that line and notes the original next to it.
enum Lifebars {
    
    private static let section = "Files"
    private static let key = "fight"
    private static let note = "IKEMEN Lab, was: "
    
    // MARK: - Finding
    
    /// All lifebars in the data folder, sorted by name
    static func installed(in root: URL) -> [LifebarInfo] {
        let data = root.appendingPathComponent("data")
        var result: [LifebarInfo] = []
        
        func scan(_ folder: URL, path: String, depth: Int) {
            let items = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
            for item in items {
                let itemPath = path + "/" + item.lastPathComponent
                if (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    if depth < 3 { scan(item, path: itemPath, depth: depth + 1) }
                } else if item.pathExtension.lowercased() == "def", DEFParser.isLifebarDefFile(item) {
                    result.append(LifebarInfo(defFile: item, path: itemPath))
                }
            }
        }
        scan(data, path: "data", depth: 0)
        
        return result.sorted {
            ($0.name.lowercased(), $0.path) < ($1.name.lowercased(), $1.path)
        }
    }
    
    /// The lifebars the game shows with the active screenpack
    static func activeDefFile(in root: URL) -> URL? {
        let systemDef = ActiveScreenpack.systemDef(in: root)
        guard let config = try? GameConfigFile(contentsOf: systemDef) else { return nil }
        let reference = config.value(key, in: section) ?? "fight.def"
        return resolve(reference, systemDef: systemDef, root: root)
    }
    
    /// The game looks next to the system.def, then in the game folder, then in data/
    private static func resolve(_ reference: String, systemDef: URL, root: URL) -> URL? {
        let reference = reference.replacingOccurrences(of: "\\", with: "/")
        return [systemDef.deletingLastPathComponent(), root, root.appendingPathComponent("data")]
            .map { $0.appendingPathComponent(reference).standardizedFileURL }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }
    
    static func isActive(_ lifebars: LifebarInfo, in root: URL) -> Bool {
        activeDefFile(in: root)?.resolvingSymlinksInPath().path.lowercased()
            == lifebars.defFile.resolvingSymlinksInPath().path.lowercased()
    }
    
    /// Path of the active lifebars below the game folder
    static func activePath(in root: URL) -> String? {
        installed(in: root).first { isActive($0, in: root) }?.path
    }
    
    /// Whether the active screenpack shows other lifebars than its own
    static func isCustomized(in root: URL) -> Bool {
        guard let config = try? GameConfigFile(contentsOf: ActiveScreenpack.systemDef(in: root)) else { return false }
        return change(in: config) != nil
    }
    
    // MARK: - Switching
    
    /// Show these lifebars with the active screenpack.
    /// - Parameter path: Path of the .def below the game folder, or nil for the screenpack's own lifebars
    static func activate(_ path: String?, in root: URL) throws {
        let systemDef = ActiveScreenpack.systemDef(in: root)
        guard FileManager.default.fileExists(atPath: systemDef.path) else {
            // Nothing was changed, so there is nothing to restore
            if path == nil { return }
            throw IkemenError.contentNotFound(ActiveScreenpack.path(in: root))
        }
        var config = try GameConfigFile(contentsOf: systemDef)
        let change = change(in: config)
        
        if let path = path {
            guard FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) else {
                throw IkemenError.contentNotFound(path)
            }
            let reference = relativePath(to: path, from: ActiveScreenpack.path(in: root))
            let own = change?.original ?? config.value(key, in: section) ?? "fight.def"
            let comment = change == nil ? config.comment(key, in: section) ?? "" : change?.comment ?? ""
            if reference.lowercased() == own.lowercased() {
                guard change != nil else { return }
                try config.set(key, to: own, in: section, comment: comment)
            } else {
                try config.set(key, to: reference, in: section, comment: " " + note + own + (comment.isEmpty ? "" : " ;" + comment))
            }
        } else {
            guard let change = change else { return }
            try config.set(key, to: change.original, in: section, comment: change.comment)
        }
        try config.write(to: systemDef)
    }
    
    /// What the line said before this app changed it, or nil if it didn't
    private static func change(in config: GameConfigFile) -> (original: String, comment: String)? {
        guard let text = config.comment(key, in: section)?.drop(while: { $0 == " " }), text.hasPrefix(note) else { return nil }
        let parts = text.dropFirst(note.count).split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
        return (parts[0].trimmingCharacters(in: .whitespaces), parts.count > 1 ? String(parts[1]) : "")
    }
    
    /// Path from the folder of one file to another, both given relative to the game folder
    static func relativePath(to target: String, from source: String) -> String {
        var target = target.split(separator: "/").map(String.init)
        var folder = source.split(separator: "/").dropLast().map(String.init)
        while let first = target.first, target.count > 1, first.lowercased() == folder.first?.lowercased() {
            target.removeFirst()
            folder.removeFirst()
        }
        return (folder.map { _ in ".." } + target).joined(separator: "/")
    }
}
