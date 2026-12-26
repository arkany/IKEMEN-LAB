import Foundation

/// Replaces and removes game files so that the old version stays in the Trash.
enum FileTrash {
    
    /// Moves an item to the Trash. Tests replace it to keep the real Trash clean.
    static var moveToTrash: (URL) throws -> Void = { url in
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }
    
    /// Copy an item into place, moving whatever is there to the Trash.
    /// The copy is finished first, so a full disk or a bad file can't cost the old version.
    static func install(_ source: URL, at destination: URL) throws {
        let fileManager = FileManager.default
        let folder = destination.deletingLastPathComponent()
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        
        let copy = folder.appendingPathComponent(".ikemenlab-\(UUID().uuidString)")
        do {
            try fileManager.copyItem(at: source, to: copy)
            if fileManager.fileExists(atPath: destination.path) {
                try moveToTrash(destination)
            }
            try fileManager.moveItem(at: copy, to: destination)
        } catch {
            try? fileManager.removeItem(at: copy)
            throw error
        }
    }
}
