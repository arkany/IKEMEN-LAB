import Foundation
import AppKit

// MARK: - Stage Info

/// Stage metadata parsed from .def files
public struct StageInfo: Identifiable, Hashable {
    public let id: String
    public let name: String
    public let author: String
    public let defFile: URL
    public let sffFile: URL?       // Sprite file for preview extraction
    public let boundLeft: Int      // Camera left bound (negative = wider stage)
    public let boundRight: Int     // Camera right bound (positive = wider stage)
    public var status: ContentStatus
    public let hasBGM: Bool        // Whether stage has background music defined
    public let modificationDate: Date?  // File modification date
    
    // Backward compatibility
    public var isDisabled: Bool {
        return status == .disabled
    }
    
    /// The .def filename for display
    public var defFileName: String {
        return defFile.lastPathComponent
    }
    
    /// Total horizontal camera range (larger = wider stage)
    public var totalWidth: Int {
        return boundRight - boundLeft
    }
    
    /// Whether this is a "wide" stage (>400 total width)
    public var isWideStage: Bool {
        return totalWidth > 400
    }
    
    /// Human-readable size category
    public var sizeCategory: String {
        if totalWidth <= 300 {
            return "Standard"
        } else if totalWidth <= 600 {
            return "Wide"
        } else {
            return "Extra Wide"
        }
    }
    
    /// How collections refer to this stage: its path below stages/ without the extension,
    /// such as "Bifrost" or "Asgard/Bifrost"
    var collectionEntry: String {
        let folder = defFile.deletingLastPathComponent().lastPathComponent
        return folder.lowercased() == "stages" ? id : "\(folder)/\(id)"
    }
    
    /// Whether a collection's stage entry means this stage. Entries from earlier
    /// versions can be a file name or just the folder name.
    func matches(collectionEntry entry: String) -> Bool {
        var name = entry.lowercased()
        if name.hasSuffix(".def") { name.removeLast(4) }
        if name == collectionEntry.lowercased() || name == id.lowercased() { return true }
        let folder = defFile.deletingLastPathComponent().lastPathComponent.lowercased()
        return folder != "stages" && name == folder
    }
    
    /// Load preview image from stage SFF (background sprite)
    public func loadPreviewImage() -> NSImage? {
        guard let sff = sffFile else { return nil }
        return SFFParser.extractStagePreview(from: sff)
    }
    
    /// Automatically inferred tags based on file name, stage name, and author
    public var inferredTags: [String] {
        return TagDetector.shared.detectTags(for: self)
    }
    
    public init(defFile: URL, status: ContentStatus = .active) {
        self.defFile = defFile
        self.id = defFile.deletingPathExtension().lastPathComponent
        self.status = status
        
        // Get file modification date
        if let attrs = try? FileManager.default.attributesOfItem(atPath: defFile.path),
           let modDate = attrs[.modificationDate] as? Date {
            self.modificationDate = modDate
        } else {
            self.modificationDate = nil
        }
        
        // Parse .def file using shared parser
        let parsed = DEFParser.parse(url: defFile)
        
        // Get name - use special extractor that handles commented names
        // Some stage files have format: name = "O";"Avalon" where real name is in comment
        let extractedName = DEFParser.extractStageName(from: defFile)
        let fallbackName = defFile.deletingPathExtension().lastPathComponent
        
        // Use extracted name if valid, otherwise fall back to filename
        if let name = extractedName, !name.isEmpty, name.count > 2 {
            self.name = name
        } else {
            // Name is too short or missing - use cleaned-up filename
            self.name = fallbackName
                .replacingOccurrences(of: "_", with: " ")
                .replacingOccurrences(of: "-", with: " ")
        }
        
        self.author = parsed?.author ?? "Unknown"
        
        // Get camera bounds from [Camera] section
        let bounds = parsed?.cameraBounds ?? (left: -150, right: 150)
        self.boundLeft = bounds.left
        self.boundRight = bounds.right
        
        // Check if stage has background music defined
        self.hasBGM = parsed?.hasBGM ?? false
        
        // Get sprite file reference
        if let sprName = parsed?.spriteFile {
            self.sffFile = DEFParser.resolve(sprName, from: defFile)
            #if DEBUG
            if sffFile == nil {
                print("[StageInfo] WARNING: SFF not found: \(sprName) for \(defFile.lastPathComponent)")
            }
            #endif
        } else {
            self.sffFile = nil
            #if DEBUG
            print("[StageInfo] WARNING: No spriteFile for \(defFile.lastPathComponent)")
            #endif
        }
    }
}
