import Foundation

// MARK: - Collection

/// A collection represents a complete game profile (roster + stages + screenpack)
struct Collection: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    var icon: String                        // SF Symbol name (e.g., "folder.fill")
    var characters: [RosterEntry]           // Ordered list with optional grid positions
    var stages: [String]                    // Stage folder names (e.g., "Bifrost")
    var screenpackPath: String?             // Relative path to screenpack (e.g., "data/MvC2")
    var lifebarsPath: String?               // Relative path to lifebars (e.g., "data/fight.def")
    var fonts: [String]                     // Font filenames owned by this collection (e.g., "motu.fnt")
    var sounds: [String]                    // Sound filenames owned by this collection (e.g., "select.mp3")
    var isDefault: Bool                     // True for "All Characters" collection
    var isActive: Bool                      // True if this collection is currently active
    var createdAt: Date
    var modifiedAt: Date
    
    // Smart Collection fields
    var isSmartCollection: Bool             // True if this is a smart collection
    var smartRules: [FilterRule]?           // Filter rules for smart collections
    var smartRuleOperator: RuleOperator?    // How to combine rules (.all or .any)
    var includeCharacters: Bool?            // Apply rules to characters
    var includeStages: Bool?                // Apply rules to stages
    
    init(id: UUID = UUID(), name: String, icon: String = "folder.fill") {
        self.id = id
        self.name = name
        self.icon = icon
        self.characters = []
        self.stages = []
        self.screenpackPath = nil
        self.lifebarsPath = nil
        self.fonts = []
        self.sounds = []
        self.isDefault = false
        self.isActive = false
        self.createdAt = Date()
        self.modifiedAt = Date()
        self.isSmartCollection = false
        self.smartRules = nil
        self.smartRuleOperator = nil
        self.includeCharacters = nil
        self.includeStages = nil
    }
}

// MARK: - Reading Saved Collections

extension Collection {
    /// Files from earlier versions lack newer fields, and must still open
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, or fallback: T) throws -> T {
            try values.decodeIfPresent(T.self, forKey: key) ?? fallback
        }
        
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        icon = try value(.icon, or: "folder.fill")
        characters = try value(.characters, or: [])
        stages = try value(.stages, or: [])
        screenpackPath = try values.decodeIfPresent(String.self, forKey: .screenpackPath)
        lifebarsPath = try values.decodeIfPresent(String.self, forKey: .lifebarsPath)
        fonts = try value(.fonts, or: [])
        sounds = try value(.sounds, or: [])
        isDefault = try value(.isDefault, or: false)
        isActive = try value(.isActive, or: false)
        createdAt = try value(.createdAt, or: Date())
        modifiedAt = try value(.modifiedAt, or: createdAt)
        isSmartCollection = try value(.isSmartCollection, or: false)
        smartRules = try values.decodeIfPresent([FilterRule].self, forKey: .smartRules)
        smartRuleOperator = try values.decodeIfPresent(RuleOperator.self, forKey: .smartRuleOperator)
        includeCharacters = try values.decodeIfPresent(Bool.self, forKey: .includeCharacters)
        includeStages = try values.decodeIfPresent(Bool.self, forKey: .includeStages)
    }
}

// MARK: - RuleOperator

/// How to combine multiple filter rules
enum RuleOperator: String, Codable {
    case all    // All rules must match (AND)
    case any    // Any rule can match (OR)
}

// MARK: - RosterEntry

/// A single entry in the roster (character reference, randomselect, or empty slot)
struct RosterEntry: Codable, Identifiable, Hashable {
    let id: UUID
    var characterFolder: String?            // nil for randomselect/empty
    var defFile: String?                    // e.g., "Ryu.def" (for chars with multiple .defs)
    var gridPosition: GridPosition?         // Optional manual grid position
    var entryType: RosterEntryType
    
    enum RosterEntryType: String, Codable {
        case character
        case randomSelect                   // "randomselect" in select.def
        case emptySlot                      // Empty line in select.def for spacing
    }
    
    /// Create a character entry
    static func character(folder: String, def: String? = nil) -> RosterEntry {
        RosterEntry(
            id: UUID(),
            characterFolder: folder,
            defFile: def,
            gridPosition: nil,
            entryType: .character
        )
    }
    
    /// Create a randomselect placeholder
    static func randomSelect() -> RosterEntry {
        RosterEntry(
            id: UUID(),
            characterFolder: nil,
            defFile: nil,
            gridPosition: nil,
            entryType: .randomSelect
        )
    }
    
    /// Create an empty slot for grid spacing
    static func emptySlot() -> RosterEntry {
        RosterEntry(
            id: UUID(),
            characterFolder: nil,
            defFile: nil,
            gridPosition: nil,
            entryType: .emptySlot
        )
    }
}

// MARK: - GridPosition

/// Grid position for manual layout control
struct GridPosition: Codable, Hashable {
    var row: Int
    var column: Int
}
