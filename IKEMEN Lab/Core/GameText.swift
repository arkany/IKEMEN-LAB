import Foundation

/// Decodes the text encodings found in MUGEN content.
///
/// Files don't say which encoding they use. Older ones are mostly Windows-1252, or
/// Shift-JIS when they come from Japan, and either one can be misread as the other.
enum GameText {
    
    static func read(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return decode(data)?.text
    }
    
    static func decode(_ data: Data) -> (text: String, encoding: String.Encoding)? {
        for encoding in candidates(for: data) {
            if let text = String(data: data, encoding: encoding) {
                return (text, encoding)
            }
        }
        return nil
    }
    
    /// Encodings to try, most likely first
    static func candidates(for data: Data) -> [String.Encoding] {
        looksLikeShiftJIS(data)
            ? [.utf8, .shiftJIS, .windowsCP1252, .isoLatin1]
            : [.utf8, .windowsCP1252, .shiftJIS, .isoLatin1]
    }
    
    /// Weighs up the bytes above ASCII. In Japanese text they come in runs; in
    /// Western text they are single accented letters between plain ones.
    static func looksLikeShiftJIS(_ data: Data) -> Bool {
        let bytes = [UInt8](data)
        var japanese = 0
        var western = 0
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            guard byte >= 0x80 else { index += 1; continue }
            
            switch byte {
            case 0x81...0x9F, 0xE0...0xFC:
                guard index + 1 < bytes.count else { return false }
                let trail = bytes[index + 1]
                guard (0x40...0xFC).contains(trail), trail != 0x7F else { return false }
                if byte == 0x82 || byte == 0x83 {
                    japanese += 3  // Kana and full-width letters
                } else if byte == 0x81 || trail >= 0x80 {
                    japanese += 1
                } else {
                    western += 1
                }
                index += 2
            case 0xA1...0xDF:
                // Half-width katakana, or a single accented capital or symbol
                var end = index
                while end < bytes.count, (0xA1...0xDF).contains(bytes[end]) { end += 1 }
                if end - index > 1 { japanese += end - index } else { western += 1 }
                index = end
            default:
                return false  // Never used by Shift-JIS
            }
        }
        return japanese > western
    }
}
