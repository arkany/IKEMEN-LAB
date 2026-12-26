import Foundation

/// Unpacks downloaded archives with the tools macOS ships, or with Homebrew's if those fail.
enum ArchiveExtractor {
    
    enum Format: String, CaseIterable {
        case zip, rar, sevenZip = "7z", ace, lzh
    }
    
    /// Detect the format from the file's contents, since names on download sites are often wrong
    static func format(of url: URL) -> Format? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 16) else { return nil }
        let bytes = [UInt8](data)
        
        func matches(_ signature: [UInt8], at offset: Int = 0) -> Bool {
            bytes.count >= offset + signature.count && Array(bytes[offset..<(offset + signature.count)]) == signature
        }
        if matches([0x50, 0x4B]) { return .zip }
        if matches(Array("Rar!".utf8)) { return .rar }
        if matches([0x37, 0x7A, 0xBC, 0xAF]) { return .sevenZip }
        if matches(Array("**ACE**".utf8), at: 7) { return .ace }
        if matches(Array("-lh".utf8), at: 2) { return .lzh }
        return nil
    }
    
    // MARK: - Extracting
    
    private struct Tool {
        let names: [String]
        let arguments: [String]
    }
    
    private static let searchPaths = ["/usr/bin", "/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin"]
    
    private static func tools(for format: Format, archive: String, destination: String) -> [Tool] {
        // macOS's tar reads zip, rar, 7z and lzh as well
        let tar = Tool(names: ["tar"], arguments: ["-xf", archive, "-C", destination])
        let sevenZip = Tool(names: ["7zz", "7z", "7za"], arguments: ["x", "-y", "-o\(destination)", archive])
        switch format {
        case .zip:
            return [Tool(names: ["ditto"], arguments: ["-xk", archive, destination]), tar, sevenZip]
        case .rar:
            let unrar = Tool(names: ["unrar"], arguments: ["x", "-y", archive, destination + "/"])
            let unar = Tool(names: ["unar"], arguments: ["-q", "-o", destination, archive])
            return [unrar, tar, sevenZip, unar]
        case .sevenZip, .lzh:
            return [tar, sevenZip]
        case .ace:
            return [Tool(names: ["unace"], arguments: ["x", "-y", archive, destination + "/"])]
        }
    }
    
    /// Extract an archive into an empty folder
    static func extract(_ archive: URL, to destination: URL) throws {
        let fileManager = FileManager.default
        guard let format = format(of: archive) else {
            throw IkemenError.installFailed("\(archive.lastPathComponent) isn't an archive IKEMEN Lab can open. It opens zip, rar, 7z, lzh and ace files.")
        }
        
        for tool in tools(for: format, archive: archive.path, destination: destination.path) {
            guard let executable = locate(tool.names) else { continue }
            if run(executable, tool.arguments), hasContents(destination) {
                removeLinks(in: destination)
                return
            }
            // Clear out what a failed tool left behind before trying the next
            for item in (try? fileManager.contentsOfDirectory(at: destination, includingPropertiesForKeys: nil)) ?? [] {
                try? fileManager.removeItem(at: item)
            }
        }
        
        let hint: String
        switch format {
        case .zip: hint = "The file may be damaged. Try downloading it again."
        case .rar, .sevenZip, .lzh: hint = "The file may be damaged. If it opens elsewhere, install 7-Zip with \"brew install sevenzip\" and try again."
        case .ace: hint = "macOS can't open ACE files. Extract it with another app, then drop the folder here."
        }
        throw IkemenError.installFailed("Could not extract \(archive.lastPathComponent). \(hint)")
    }
    
    private static func locate(_ names: [String]) -> URL? {
        for name in names {
            for path in searchPaths {
                let candidate = "\(path)/\(name)"
                if FileManager.default.isExecutableFile(atPath: candidate) {
                    return URL(fileURLWithPath: candidate)
                }
            }
        }
        return nil
    }
    
    private static func run(_ executable: URL, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        // Without input, a password prompt fails instead of waiting forever
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return false
        }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
    
    private static func hasContents(_ folder: URL) -> Bool {
        !((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).isEmpty
    }
    
    /// Game content never needs links, and one could point outside the game folder
    static func removeLinks(in folder: URL) {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey]) else { return }
        for case let item as URL in enumerator {
            if (try? item.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
                try? fileManager.removeItem(at: item)
            }
        }
    }
}
