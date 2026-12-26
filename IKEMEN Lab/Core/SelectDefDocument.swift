import Foundation

/// An editable select.def that keeps everything it doesn't understand.
///
/// Edits change single entries. Comments, per-character options (stages, music,
/// order), slot groups, other sections, line endings and the file's text encoding
/// are written back as they were read.
struct SelectDefDocument {
    
    static let charactersSection = "characters"
    static let stagesSection = "extrastages"
    
    /// A line of the file, with its original line ending kept separately.
    private struct Line {
        var text: String
        var ending: String
    }
    
    /// A roster or stage entry on one line.
    struct Entry {
        /// Position of the line in the document
        let lineIndex: Int
        /// Path as written, with forward slashes (e.g. "kfm" or "kfm/alt.def")
        let path: String
        /// Whether the entry is commented out
        let isDisabled: Bool
        /// Whether the entry sits inside a `slot = { ... }` group
        let isInSlotGroup: Bool
        
        /// Character folder the entry points to, without a leading "chars/"
        var characterFolder: String {
            var parts = path.split(separator: "/").map(String.init)
            if parts.count > 1 && parts[0].lowercased() == "chars" {
                parts.removeFirst()
            }
            return parts.first ?? path
        }
    }
    
    private static let encodings: [String.Encoding] = [.utf8, .windowsCP1252, .shiftJIS, .isoLatin1]
    
    /// Entries that fill a slot without naming a character
    private static let placeholders: Set<String> = ["empty", "random", "randomselect"]
    
    private var lines: [Line]
    private let encoding: String.Encoding
    
    // MARK: - Reading and Writing
    
    init(text: String, encoding: String.Encoding = .utf8) {
        self.encoding = encoding
        self.lines = Self.splitLines(text)
    }
    
    init(contentsOf url: URL) throws {
        let data = try Data(contentsOf: url)
        for encoding in Self.encodings {
            if let text = String(data: data, encoding: encoding) {
                self.init(text: text, encoding: encoding)
                return
            }
        }
        throw CocoaError(.fileReadInapplicableStringEncoding)
    }
    
    var text: String {
        lines.map { $0.text + $0.ending }.joined()
    }
    
    func write(to url: URL) throws {
        guard let data = text.data(using: encoding) else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        try data.write(to: url, options: .atomic)
    }
    
    /// Splits on scalars, because Swift treats "\r\n" as a single character.
    private static func splitLines(_ text: String) -> [Line] {
        var result: [Line] = []
        var current = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if scalar == "\n" {
                var ending = "\n"
                if current.last == "\r" {
                    current.removeLast()
                    ending = "\r\n"
                }
                result.append(Line(text: String(current), ending: ending))
                current = String.UnicodeScalarView()
            } else {
                current.append(scalar)
            }
        }
        if !current.isEmpty {
            result.append(Line(text: String(current), ending: ""))
        }
        return result
    }
    
    private var lineEnding: String {
        lines.first?.ending == "\r\n" ? "\r\n" : "\n"
    }
    
    // MARK: - Entries
    
    /// All entries in a section, in file order. Placeholders such as "empty" are left out.
    func entries(in section: String) -> [Entry] {
        var result: [Entry] = []
        var currentSection: String?
        var isInSlotGroup = false
        
        for (index, line) in lines.enumerated() {
            if let name = Self.sectionName(of: line.text) {
                currentSection = name
                isInSlotGroup = false
                continue
            }
            guard currentSection == section else { continue }
            
            let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.hasPrefix(";") {
                if Self.opensSlotGroup(trimmed) {
                    isInSlotGroup = !trimmed.contains("}")
                    continue
                }
                if trimmed.hasPrefix("}") {
                    isInSlotGroup = false
                    continue
                }
            }
            
            guard let range = Self.pathRange(in: line.text) else { continue }
            let path = line.text[range].replacingOccurrences(of: "\\", with: "/")
            if Self.placeholders.contains(path.lowercased()) { continue }
            
            result.append(Entry(
                lineIndex: index,
                path: path,
                isDisabled: trimmed.hasPrefix(";"),
                isInSlotGroup: isInSlotGroup
            ))
        }
        return result
    }
    
    /// Whether a line starts a `slot = {` group. Other options can contain braces too.
    private static func opensSlotGroup(_ line: String) -> Bool {
        guard line.contains("{") else { return false }
        let key = line.prefix { $0 != "=" && $0 != "{" }
        return key.trimmingCharacters(in: .whitespaces).lowercased() == "slot"
    }
    
    private static func sectionName(of line: String) -> String? {
        // The first line can start with a byte order mark
        let trimmed = line.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        guard trimmed.hasPrefix("["), let end = trimmed.firstIndex(of: "]") else { return nil }
        return trimmed[trimmed.index(after: trimmed.startIndex)..<end].lowercased()
    }
    
    /// Range of the path on an entry line, commented out or not
    private static func pathRange(in line: String) -> Range<String.Index>? {
        var start = line.startIndex
        while start < line.endIndex, line[start].isWhitespace || line[start] == ";" {
            start = line.index(after: start)
        }
        var end = line[start...].firstIndex { $0 == "," || $0 == ";" } ?? line.endIndex
        while end > start, line[line.index(before: end)].isWhitespace {
            end = line.index(before: end)
        }
        return start < end ? start..<end : nil
    }
    
    /// Text of an entry's line as it reads when enabled, including its options
    func enabledText(of entry: Entry) -> String {
        String(lines[entry.lineIndex].text.drop { $0.isWhitespace || $0 == ";" })
    }
    
    /// Everything outside the character and stage lists, such as [Options], with its headers
    var otherSections: String {
        var result = ""
        var isKept = false
        for line in lines {
            if let name = Self.sectionName(of: line.text) {
                isKept = name != Self.charactersSection && name != Self.stagesSection
            }
            if isKept { result += line.text + "\n" }
        }
        return result.trimmingCharacters(in: .newlines)
    }
    
    // MARK: - Editing
    
    mutating func setDisabled(_ disabled: Bool, for entry: Entry) {
        guard entry.isDisabled != disabled else { return }
        let text = lines[entry.lineIndex].text
        if disabled {
            lines[entry.lineIndex].text = ";" + text
        } else {
            lines[entry.lineIndex].text = String(text.drop { $0.isWhitespace || $0 == ";" })
        }
    }
    
    /// Remove entries. Pass entries from a single call to `entries(in:)`.
    mutating func remove(_ entries: [Entry]) {
        for index in entries.map(\.lineIndex).sorted(by: >) {
            lines.remove(at: index)
        }
    }
    
    /// Change where an entry points, keeping its options
    mutating func setPath(_ path: String, for entry: Entry) {
        guard let range = Self.pathRange(in: lines[entry.lineIndex].text) else { return }
        lines[entry.lineIndex].text.replaceSubrange(range, with: path)
    }
    
    /// Insert an entry at the top of a section, adding the section if it is missing
    mutating func insert(_ path: String, in section: String, header: String) {
        let ending = lineEnding
        if let index = lines.firstIndex(where: { Self.sectionName(of: $0.text) == section }) {
            if lines[index].ending.isEmpty { lines[index].ending = ending }
            lines.insert(Line(text: path, ending: ending), at: index + 1)
        } else {
            if let last = lines.indices.last {
                if lines[last].ending.isEmpty { lines[last].ending = ending }
                lines.append(Line(text: "", ending: ending))
            }
            lines.append(Line(text: "[\(header)]", ending: ending))
            lines.append(Line(text: path, ending: ending))
        }
    }
    
    /// Reorder characters among the lines they already occupy, so comments, empty
    /// slots and slot groups stay where they are. Unlisted characters go last.
    mutating func reorderCharacters(_ folders: [String]) {
        let movable = entries(in: Self.charactersSection).filter { !$0.isDisabled && !$0.isInSlotGroup }
        var remaining = movable
        var sorted: [Entry] = []
        for folder in folders {
            if let index = remaining.firstIndex(where: { $0.characterFolder.lowercased() == folder.lowercased() }) {
                sorted.append(remaining.remove(at: index))
            }
        }
        sorted.append(contentsOf: remaining)
        
        let texts = sorted.map { lines[$0.lineIndex].text }
        for (slot, text) in zip(movable, texts) {
            lines[slot.lineIndex].text = text
        }
    }
}
