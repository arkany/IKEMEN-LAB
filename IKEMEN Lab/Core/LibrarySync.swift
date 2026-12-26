import Foundation

/// Works out how the library changed since the last scan
enum LibrarySync {
    
    /// What identifies a character apart from its folder
    struct Identity: Hashable {
        let name: String
        let author: String
        
        init(name: String, author: String) {
            self.name = name.lowercased()
            self.author = author.lowercased()
        }
    }
    
    /// Pair folders that disappeared with new ones holding the same character, so tags survive
    /// a rename in Finder. Skips anything ambiguous, such as two folders with the same character.
    static func renames(missing: [(id: String, identity: Identity)], added: [(id: String, identity: Identity)]) -> [(from: String, to: String)] {
        let missingByIdentity = Dictionary(grouping: missing, by: \.identity)
        let addedByIdentity = Dictionary(grouping: added, by: \.identity)
        return missing.compactMap { old in
            guard missingByIdentity[old.identity]?.count == 1,
                  let matches = addedByIdentity[old.identity], matches.count == 1 else { return nil }
            return (old.id, matches[0].id)
        }
    }
    
    /// When an item was put in its folder
    static func dateAdded(_ url: URL) -> Date {
        let values = try? url.resourceValues(forKeys: [.addedToDirectoryDateKey, .creationDateKey])
        return values?.addedToDirectoryDate ?? values?.creationDate ?? Date()
    }
    
    // MARK: - Character Traits
    
    /// Whether a character was drawn for high resolutions, going by its coordinate space.
    /// Classic characters use 320x240.
    static func isHD(_ defFile: URL) -> Bool {
        guard let localcoord = DEFParser.parse(url: defFile)?.value(for: "localcoord", inSection: "info"),
              let width = localcoord.split(separator: ",").first.flatMap({ Double($0.trimmingCharacters(in: .whitespaces)) }) else { return false }
        return width >= 640
    }
    
    /// Whether a character has its own AI. Those check AILevel to tell when the computer plays.
    static func hasAI(_ defFile: URL) -> Bool {
        let files = DEFParser.parse(url: defFile)?.sectionValues["files"] ?? [:]
        let codeFiles = files.filter { key, _ in
            key == "cmd" || key == "cns" || key == "stcommon" || (key.hasPrefix("st") && key.dropFirst(2).allSatisfy(\.isNumber))
        }
        return Set(codeFiles.values).contains { reference in
            // The shared common states of the game itself say nothing about the character
            guard let file = DEFParser.resolve(reference, from: defFile),
                  file.path.hasPrefix(defFile.deletingLastPathComponent().path),
                  let code = DEFParser.readFileContent(from: file) else { return false }
            return code.components(separatedBy: .newlines).contains { line in
                let code = line.prefix { $0 != ";" }
                return code.range(of: "ailevel", options: .caseInsensitive) != nil
            }
        }
    }
}
