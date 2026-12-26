import Foundation

/// Edits single values in an INI-style game file (.def or .ini) and leaves every other byte alone.
struct GameConfigFile {
    
    /// Latin-1 maps each byte to one character, so any encoding survives a round trip
    private var lines: [String]
    private let encoding: String.Encoding
    
    init(contentsOf url: URL) throws {
        let data = try Data(contentsOf: url)
        encoding = GameText.decode(data)?.encoding ?? .utf8
        // Split bytes rather than text, because Swift treats "\r\n" as a single character
        lines = data.split(separator: 0x0A, omittingEmptySubsequences: false)
            .map { String(data: Data($0), encoding: .isoLatin1) ?? "" }
    }
    
    func write(to url: URL) throws {
        guard let data = lines.joined(separator: "\n").data(using: .isoLatin1) else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        try data.write(to: url, options: .atomic)
    }
    
    // MARK: - Lines
    
    private static func trim(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    private static func sectionName(_ line: String) -> String? {
        // The first line can start with a byte order mark
        let trimmed = trim(line).drop { "\u{EF}\u{BB}\u{BF}".contains($0) }
        guard trimmed.hasPrefix("["), let end = trimmed.firstIndex(of: "]") else { return nil }
        return trim(String(trimmed.dropFirst().prefix(upTo: end))).lowercased()
    }
    
    /// Lines that set a key in a section. Sections and keys ignore case, and either can repeat.
    private func indices(of key: String, in section: String?) -> [Int] {
        var current: String?
        var result: [Int] = []
        for (index, line) in lines.enumerated() {
            if let name = Self.sectionName(line) {
                current = name
                continue
            }
            guard section == nil || current == section?.lowercased() else { continue }
            guard let equals = line.firstIndex(of: "="), !Self.trim(line).hasPrefix(";") else { continue }
            if Self.trim(String(line[..<equals])).lowercased() == key.lowercased() {
                result.append(index)
            }
        }
        return result
    }
    
    /// Text bytes as Latin-1, so they can go into a line
    private func raw(_ text: String) throws -> String {
        guard let data = text.data(using: encoding), let raw = String(data: data, encoding: .isoLatin1) else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        return raw
    }
    
    private func decoded(_ raw: String) -> String {
        raw.data(using: .isoLatin1).flatMap { String(data: $0, encoding: encoding) } ?? raw
    }
    
    // MARK: - Values
    
    /// The value the game uses, without its comment and quotes. A later line replaces an earlier one.
    func value(_ key: String, in section: String?) -> String? {
        guard let index = indices(of: key, in: section).last else { return nil }
        return decoded(Self.trim(parts(of: lines[index]).value).replacingOccurrences(of: "\"", with: ""))
    }
    
    /// The section that holds a key
    func section(of key: String) -> String? {
        guard let index = indices(of: key, in: nil).last else { return nil }
        return lines[..<index].last { Self.sectionName($0) != nil }.flatMap { Self.sectionName($0) }
    }
    
    /// The comment after a value: everything behind the semicolon, spaces included
    func comment(_ key: String, in section: String?) -> String? {
        guard let index = indices(of: key, in: section).last else { return nil }
        let comment = parts(of: lines[index]).comment
        return comment.isEmpty ? nil : decoded(comment.dropFirst().trimmingCharacters(in: .newlines))
    }
    
    private func parts(of line: String) -> (key: String, value: String, comment: String) {
        guard let equals = line.firstIndex(of: "=") else { return (line, "", "") }
        let start = line.index(after: equals)
        var isQuoted = false
        var end = line.endIndex
        for index in line[start...].indices {
            if line[index] == "\"" { isQuoted.toggle() }
            if line[index] == ";", !isQuoted { end = index; break }
        }
        return (String(line[...equals]), String(line[start..<end]), String(line[end...]))
    }
    
    /// Set a value everywhere the key appears in the section, or add it below the section's header.
    /// - Parameter comment: Replaces the comment after the value. Pass nil to keep the comment, or "" to drop it.
    mutating func set(_ key: String, to value: String, in section: String, comment: String? = nil) throws {
        let value = try raw(value)
        let newComment = try comment.map { $0.isEmpty ? "" : ";" + (try raw($0)) }
        let indices = indices(of: key, in: section)
        
        guard indices.isEmpty else {
            for index in indices {
                let hasReturn = lines[index].hasSuffix("\r")
                let parts = parts(of: lines[index].trimmingCharacters(in: .newlines))
                let kept = newComment ?? parts.comment
                
                // Keep the spaces around the value, which often line up with other lines
                let isEmpty = Self.trim(parts.value).isEmpty
                let before = isEmpty ? " " : String(parts.value.prefix { $0 == " " || $0 == "\t" })
                let after = isEmpty ? "" : String(parts.value.reversed().prefix { $0 == " " || $0 == "\t" }.reversed())
                lines[index] = parts.key + before + value
                    + (kept.isEmpty ? "" : (after.isEmpty ? " " : after) + kept)
                    + (hasReturn ? "\r" : "")
            }
            return
        }
        
        let hasReturn = lines.first?.hasSuffix("\r") ?? false
        let ending = hasReturn ? "\r" : ""
        let line = "\(key) = \(value)" + (newComment.map { $0.isEmpty ? "" : " " + $0 } ?? "") + ending
        if let header = lines.firstIndex(where: { Self.sectionName($0) == section.lowercased() }) {
            lines.insert(line, at: header + 1)
        } else {
            lines.append(contentsOf: ["[\(section)]" + ending, line, ""])
        }
    }
    
    /// Replace a value in every section, such as a file name used by several keys
    mutating func replaceValues(equalTo old: String, with new: String) throws {
        let old = try raw(old), new = try raw(new)
        for index in lines.indices where !Self.trim(lines[index]).hasPrefix(";") {
            let parts = parts(of: lines[index])
            let value = Self.trim(parts.value).replacingOccurrences(of: "\"", with: "")
            guard value == old, !value.isEmpty, let range = parts.value.range(of: old) else { continue }
            lines[index] = parts.key + parts.value.replacingCharacters(in: range, with: new) + parts.comment
        }
    }
}
