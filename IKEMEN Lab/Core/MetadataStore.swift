import Foundation
import GRDB

// MARK: - Database Records

/// Character metadata stored in SQLite
public struct CharacterRecord: Codable, FetchableRecord, PersistableRecord, Identifiable {
    public static let databaseTableName = "characters"
    
    public var id: String              // Folder name (primary key)
    public var name: String            // Display name from .def
    public var author: String
    public var versionDate: String?
    public var spriteFile: String?
    public var folderPath: String      // Full path to character directory
    public var installedAt: Date
    public var updatedAt: Date
    
    // Future fields for tagging/collections
    public var sourceGame: String?     // e.g., "Street Fighter", "KOF"
    public var style: String?          // e.g., "POTS", "MVC2", "Anime"
    public var isHD: Bool?
    public var hasAI: Bool?
    public var tags: String?           // Comma-separated inferred tags
}

/// Stage metadata stored in SQLite
public struct StageRecord: Codable, FetchableRecord, PersistableRecord, Identifiable {
    public static let databaseTableName = "stages"
    
    public var id: String              // Stage filename without extension (primary key)
    public var name: String            // Display name from .def
    public var author: String
    public var filePath: String        // Full path to .def file
    public var installedAt: Date
    public var updatedAt: Date
    
    // Future fields
    public var sourceGame: String?
    public var resolution: String?     // e.g., "1280x720", "640x480"
}

/// Recently installed content for dashboard
public struct RecentInstall: Codable, FetchableRecord {
    public var id: String
    public var name: String
    public var type: String            // "character" or "stage"
    public var installedAt: Date
    public var folderPath: String       // Full path to character folder or stage def file
    public var author: String           // Author for display
    
    /// Check if the content still exists on disk
    public var existsOnDisk: Bool {
        // folderPath is already the full path from the database
        // For characters: full path to character directory
        // For stages: full path to .def file
        return FileManager.default.fileExists(atPath: folderPath)
    }
}

/// Metadata scraped from web browser extension
public struct ScrapedMetadata: Codable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "scraped_metadata"
    
    public var characterId: String      // Foreign key to characters.id
    public var name: String?
    public var author: String?
    public var version: String?
    public var description: String?
    public var tags: String?            // Comma-separated tags
    public var sourceUrl: String
    public var scrapedAt: Date
    
    public init(characterId: String, name: String?, author: String?, version: String?, description: String?, tags: [String]?, sourceUrl: String, scrapedAt: Date) {
        self.characterId = characterId
        self.name = name
        self.author = author
        self.version = version
        self.description = description
        self.tags = tags?.joined(separator: ",")
        self.sourceUrl = sourceUrl
        self.scrapedAt = scrapedAt
    }
}

/// Custom tags assigned by users
public struct CharacterCustomTag: Codable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "character_custom_tags"
    
    public var characterId: String
    public var tag: String
    public var createdAt: Date
}

// MARK: - Metadata Store

/// SQLite-backed metadata index for characters and stages
/// Provides fast search, filtering, and recently installed queries
public final class MetadataStore {
    
    // MARK: - Singleton
    
    public static let shared = MetadataStore()
    
    // MARK: - Properties
    
    private var dbQueue: DatabaseQueue?
    private let fileManager = FileManager.default
    
    // MARK: - Initialization
    
    private init() {}
    
    // MARK: - Database Setup
    
    /// Initialize the database at the given location
    /// Call this once at app startup with the Ikemen GO working directory
    public func initialize(workingDir: URL) throws {
        let dbPath = workingDir.appendingPathComponent("ikemenlab.sqlite").path
        
        var config = Configuration()
        config.foreignKeysEnabled = true
        config.readonly = false
        
        // Don't keep writing to the previous game folder if this one can't be opened
        dbQueue = nil
        dbQueue = try DatabaseQueue(path: dbPath, configuration: config)
        
        try dbQueue?.write { db in
            try createTablesIfNeeded(db)
        }
    }
    
    /// Create database schema
    private func createTablesIfNeeded(_ db: Database) throws {
        // Characters table
        try db.create(table: "characters", ifNotExists: true) { t in
            t.column("id", .text).primaryKey()
            t.column("name", .text).notNull().indexed()
            t.column("author", .text).notNull().indexed()
            t.column("versionDate", .text)
            t.column("spriteFile", .text)
            t.column("folderPath", .text).notNull()
            t.column("installedAt", .datetime).notNull()
            t.column("updatedAt", .datetime).notNull()
            t.column("sourceGame", .text)
            t.column("style", .text)
            t.column("isHD", .boolean)
            t.column("hasAI", .boolean)
        }
        
        // Stages table
        try db.create(table: "stages", ifNotExists: true) { t in
            t.column("id", .text).primaryKey()
            t.column("name", .text).notNull().indexed()
            t.column("author", .text).notNull().indexed()
            t.column("filePath", .text).notNull()
            t.column("installedAt", .datetime).notNull()
            t.column("updatedAt", .datetime).notNull()
            t.column("sourceGame", .text)
            t.column("resolution", .text)
        }
        
        // Scraped metadata table (from browser extension)
        try db.create(table: "scraped_metadata", ifNotExists: true) { t in
            t.column("characterId", .text).notNull()
                .indexed()
                .references("characters", onDelete: .cascade)
            t.column("name", .text)
            t.column("author", .text)
            t.column("version", .text)
            t.column("description", .text)
            t.column("tags", .text)
            t.column("sourceUrl", .text).notNull()
            t.column("scrapedAt", .datetime).notNull()
        }

        // Custom tags assigned to characters
        try db.create(table: "character_custom_tags", ifNotExists: true) { t in
            t.column("characterId", .text).notNull()
                .indexed()
                .references("characters", onDelete: .cascade)
            t.column("tag", .text).notNull()
            t.column("createdAt", .datetime).notNull()
        }
        
        // Add tags column if it doesn't exist (migration)
        let characterColumns = try db.columns(in: "characters").map { $0.name }
        if !characterColumns.contains("tags") {
            try db.alter(table: "characters") { t in
                t.add(column: "tags", .text)
            }
        }
        
        // Full-text search indexes (for future advanced search)
        try db.execute(sql: """
            CREATE INDEX IF NOT EXISTS idx_characters_name_author 
            ON characters(name COLLATE NOCASE, author COLLATE NOCASE)
        """)
        
        try db.execute(sql: """
            CREATE INDEX IF NOT EXISTS idx_characters_tags 
            ON characters(tags COLLATE NOCASE)
        """)

        try db.execute(sql: """
            CREATE UNIQUE INDEX IF NOT EXISTS idx_character_custom_tags_unique
            ON character_custom_tags(characterId, tag COLLATE NOCASE)
        """)

        try db.execute(sql: """
            CREATE INDEX IF NOT EXISTS idx_character_custom_tags_tag
            ON character_custom_tags(tag COLLATE NOCASE)
        """)
        
        try db.execute(sql: """
            CREATE INDEX IF NOT EXISTS idx_stages_name_author 
            ON stages(name COLLATE NOCASE, author COLLATE NOCASE)
        """)
    }
    
    // MARK: - Character Operations
    
    /// Insert or update a character record
    public func upsertCharacter(_ record: CharacterRecord) throws {
        try dbQueue?.write { db in
            try record.save(db)
        }
    }
    
    /// Insert or update character from CharacterInfo
    public func indexCharacter(_ info: CharacterInfo) throws {
        // An install counts as new, but keeps what was entered by hand
        try upsertCharacter(record(for: info, existing: try character(id: info.id), installedAt: Date()))
    }
    
    private func record(for info: CharacterInfo, existing: CharacterRecord?, installedAt: Date) -> CharacterRecord {
        let tags = info.inferredTags.joined(separator: ",")
        return CharacterRecord(
            id: info.id,
            name: info.displayName,
            author: info.author,
            versionDate: info.versionDate.isEmpty ? nil : info.versionDate,
            spriteFile: info.spriteFile,
            folderPath: info.directory.path,
            installedAt: installedAt,
            updatedAt: Date(),
            sourceGame: existing?.sourceGame,
            style: existing?.style,
            isHD: LibrarySync.isHD(info.defFile),
            hasAI: LibrarySync.hasAI(info.defFile),
            tags: tags.isEmpty ? nil : tags
        )
    }
    
    /// Move a character's record, tags and web details to its new folder name
    public func renameCharacter(from oldId: String, to newId: String, directory: URL) throws {
        guard oldId != newId else { return }
        try dbQueue?.write { db in
            guard var record = try CharacterRecord.fetchOne(db, key: oldId) else { return }
            record.id = newId
            record.folderPath = directory.path
            record.updatedAt = Date()
            try record.save(db)
            for table in [CharacterCustomTag.databaseTableName, ScrapedMetadata.databaseTableName] {
                try db.execute(sql: "UPDATE OR IGNORE \(table) SET characterId = ? WHERE characterId = ?", arguments: [newId, oldId])
            }
            _ = try CharacterRecord.deleteOne(db, key: oldId)
        }
    }
    
    /// Delete a character by ID
    public func deleteCharacter(id: String) throws {
        try dbQueue?.write { db in
            _ = try CharacterRecord.deleteOne(db, key: id)
        }
    }
    
    /// Get all characters
    public func allCharacters() throws -> [CharacterRecord] {
        try dbQueue?.read { db in
            try CharacterRecord.order(Column("name").collating(.localizedCaseInsensitiveCompare)).fetchAll(db)
        } ?? []
    }
    
    /// Search characters by name, author, or tags
    public func searchCharacters(query: String) throws -> [CharacterRecord] {
        guard !query.isEmpty else {
            return try allCharacters()
        }
        
        let pattern = "%\(query)%"
        return try dbQueue?.read { db in
            let sql = """
                SELECT DISTINCT characters.*
                FROM characters
                LEFT JOIN character_custom_tags
                    ON characters.id = character_custom_tags.characterId
                WHERE characters.name LIKE ?
                   OR characters.author LIKE ?
                   OR characters.tags LIKE ?
                   OR character_custom_tags.tag LIKE ?
                ORDER BY characters.name COLLATE NOCASE
            """
            return try CharacterRecord.fetchAll(db, sql: sql, arguments: [pattern, pattern, pattern, pattern])
        } ?? []
    }
    
    /// Get character by ID
    public func character(id: String) throws -> CharacterRecord? {
        try dbQueue?.read { db in
            try CharacterRecord.fetchOne(db, key: id)
        }
    }
    
    /// Get character count
    public func characterCount() throws -> Int {
        try dbQueue?.read { db in
            try CharacterRecord.fetchCount(db)
        } ?? 0
    }
    
    // MARK: - Stage Operations
    
    /// Insert or update a stage record
    public func upsertStage(_ record: StageRecord) throws {
        try dbQueue?.write { db in
            try record.save(db)
        }
    }
    
    /// Insert or update stage from StageInfo
    public func indexStage(_ info: StageInfo) throws {
        let record = StageRecord(
            id: info.id,
            name: info.name,
            author: info.author,
            filePath: info.defFile.path,
            installedAt: Date(),
            updatedAt: Date(),
            sourceGame: nil,
            resolution: nil
        )
        try upsertStage(record)
    }
    
    /// Delete a stage by ID
    public func deleteStage(id: String) throws {
        try dbQueue?.write { db in
            _ = try StageRecord.deleteOne(db, key: id)
        }
    }
    
    /// Get all stages
    public func allStages() throws -> [StageRecord] {
        try dbQueue?.read { db in
            try StageRecord.order(Column("name").collating(.localizedCaseInsensitiveCompare)).fetchAll(db)
        } ?? []
    }
    
    /// Search stages by name or author
    public func searchStages(query: String) throws -> [StageRecord] {
        guard !query.isEmpty else {
            return try allStages()
        }
        
        let pattern = "%\(query)%"
        return try dbQueue?.read { db in
            try StageRecord
                .filter(Column("name").like(pattern) || Column("author").like(pattern))
                .order(Column("name").collating(.localizedCaseInsensitiveCompare))
                .fetchAll(db)
        } ?? []
    }
    
    /// Get stage count
    public func stageCount() throws -> Int {
        try dbQueue?.read { db in
            try StageRecord.fetchCount(db)
        } ?? 0
    }
    
    // MARK: - Combined Operations
    
    /// Get recently installed content (characters + stages combined)
    public func recentlyInstalled(limit: Int = 10) throws -> [RecentInstall] {
        try dbQueue?.read { db in
            let sql = """
                SELECT id, name, 'character' as type, installedAt, folderPath, author FROM characters
                UNION ALL
                SELECT id, name, 'stage' as type, installedAt, filePath as folderPath, author FROM stages
                ORDER BY installedAt DESC
                LIMIT ?
            """
            return try RecentInstall.fetchAll(db, sql: sql, arguments: [limit])
        } ?? []
    }
    
    /// Search both characters and stages
    public func searchAll(query: String) throws -> (characters: [CharacterRecord], stages: [StageRecord]) {
        let characters = try searchCharacters(query: query)
        let stages = try searchStages(query: query)
        return (characters, stages)
    }
    
    // MARK: - Sync Operations
    
    /// Bring the database in step with what was found in the game folder.
    /// - Parameter workingDir: The game folder. Nothing is deleted unless its folders can be read.
    /// - Returns: Characters whose folders were renamed outside the app
    @discardableResult
    public func sync(characters: [CharacterInfo], stages: [StageInfo], in workingDir: URL) throws -> [(from: String, to: String)] {
        guard isInitialized else { return [] }
        let renames = try syncCharacters(characters, in: workingDir)
        try syncStages(stages, in: workingDir)
        return renames
    }
    
    private func syncCharacters(_ characters: [CharacterInfo], in workingDir: URL) throws -> [(from: String, to: String)] {
        let charsDir = workingDir.appendingPathComponent("chars")
        guard let folders = try? fileManager.contentsOfDirectory(atPath: charsDir.path) else { return [] }
        
        var existing = Dictionary(uniqueKeysWithValues: try allCharacters().map { ($0.id, $0) })
        // A folder that's still there but can't be read as a character keeps its record
        var missing = Set(existing.keys).subtracting(folders)
        let added = characters.filter { existing[$0.id] == nil }
        
        // Carry tags over before the old records go
        let renames = LibrarySync.renames(
            missing: missing.compactMap { existing[$0] }.map { ($0.id, .init(name: $0.name, author: $0.author)) },
            added: added.map { ($0.id, .init(name: $0.displayName, author: $0.author)) }
        )
        for rename in renames {
            try renameCharacter(from: rename.from, to: rename.to, directory: charsDir.appendingPathComponent(rename.to))
            existing[rename.to] = try character(id: rename.to)
            missing.remove(rename.from)
        }
        
        for info in characters {
            let old = existing[info.id]
            if let old = old, old.name == info.displayName, old.author == info.author, old.folderPath == info.directory.path,
               old.hasAI != nil, old.updatedAt >= modificationDate(info.directory, info.defFile) { continue }
            let installedAt = old?.installedAt ?? LibrarySync.dateAdded(info.directory)
            try upsertCharacter(record(for: info, existing: old, installedAt: installedAt))
        }
        for id in missing {
            try deleteCharacter(id: id)
        }
        return renames
    }
    
    private func syncStages(_ stages: [StageInfo], in workingDir: URL) throws {
        let stagesDir = workingDir.appendingPathComponent("stages")
        guard (try? fileManager.contentsOfDirectory(atPath: stagesDir.path)) != nil else { return }
        
        let existing = Dictionary(uniqueKeysWithValues: try allStages().map { ($0.id, $0) })
        for info in stages {
            let old = existing[info.id]
            if let old = old, old.name == info.name, old.author == info.author, old.filePath == info.defFile.path { continue }
            try upsertStage(StageRecord(
                id: info.id,
                name: info.name,
                author: info.author,
                filePath: info.defFile.path,
                installedAt: old?.installedAt ?? LibrarySync.dateAdded(info.defFile),
                updatedAt: Date(),
                sourceGame: old?.sourceGame,
                resolution: old?.resolution
            ))
        }
        
        let found = Set(stages.map(\.id))
        for record in existing.values where !found.contains(record.id) && !fileManager.fileExists(atPath: record.filePath) {
            try deleteStage(id: record.id)
        }
    }
    
    private func modificationDate(_ urls: URL...) -> Date {
        urls.compactMap { (try? fileManager.attributesOfItem(atPath: $0.path))?[.modificationDate] as? Date }.max() ?? .distantPast
    }
    
    // MARK: - Distinct Values for Autocomplete
    
    /// Get all distinct authors from characters
    public func distinctAuthors() throws -> [String] {
        try dbQueue?.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT DISTINCT author
                FROM characters
                WHERE author != '' AND author IS NOT NULL
                ORDER BY author COLLATE NOCASE
            """)
            return rows.compactMap { $0["author"] as String? }
        } ?? []
    }
    
    /// Get all distinct source games from characters
    public func distinctSourceGames() throws -> [String] {
        try dbQueue?.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT DISTINCT sourceGame
                FROM characters
                WHERE sourceGame != '' AND sourceGame IS NOT NULL
                ORDER BY sourceGame COLLATE NOCASE
            """)
            return rows.compactMap { $0["sourceGame"] as String? }
        } ?? []
    }
    
    /// Get all distinct styles from characters
    public func distinctStyles() throws -> [String] {
        try dbQueue?.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT DISTINCT style
                FROM characters
                WHERE style != '' AND style IS NOT NULL
                ORDER BY style COLLATE NOCASE
            """)
            return rows.compactMap { $0["style"] as String? }
        } ?? []
    }

    // MARK: - Custom Tag Operations

    private func normalizeTag(_ tag: String) -> String {
        tag.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Get all custom tags (distinct)
    public func allCustomTags() throws -> [String] {
        try dbQueue?.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT DISTINCT tag
                FROM character_custom_tags
                ORDER BY tag COLLATE NOCASE
            """)
            return rows.compactMap { $0["tag"] as String? }
        } ?? []
    }
    
    /// Get the most recently used tags (by most recent createdAt)
    public func recentCustomTags(limit: Int = 5) throws -> [String] {
        try dbQueue?.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT tag, MAX(createdAt) as lastUsed
                FROM character_custom_tags
                GROUP BY tag
                ORDER BY lastUsed DESC
                LIMIT ?
            """, arguments: [limit])
            return rows.compactMap { $0["tag"] as String? }
        } ?? []
    }

    /// Get custom tags for a character
    public func customTags(for characterId: String) throws -> [String] {
        try dbQueue?.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT tag
                    FROM character_custom_tags
                    WHERE characterId = ?
                    ORDER BY tag COLLATE NOCASE
                """,
                arguments: [characterId]
            )
            return rows.compactMap { $0["tag"] as String? }
        } ?? []
    }

    /// Get custom tags map for multiple characters
    public func customTagsMap(for characterIds: [String]) throws -> [String: [String]] {
        guard !characterIds.isEmpty else { return [:] }
        return try dbQueue?.read { db in
            let placeholders = Array(repeating: "?", count: characterIds.count).joined(separator: ",")
            let sql = """
                SELECT characterId, tag
                FROM character_custom_tags
                WHERE characterId IN (\(placeholders))
                ORDER BY tag COLLATE NOCASE
            """
            let rows = try Row.fetchAll(db, sql: sql, arguments: StatementArguments(characterIds))
            var result: [String: [String]] = [:]
            for row in rows {
                guard let id = row["characterId"] as String?,
                      let tag = row["tag"] as String? else { continue }
                result[id, default: []].append(tag)
            }
            return result
        } ?? [:]
    }

    /// Assign a custom tag to characters
    /// Uses case-insensitive matching: if "DC" exists, adding "dc" will use "DC"
    public func assignCustomTag(_ tag: String, to characterIds: [String]) throws {
        let normalized = normalizeTag(tag)
        guard !normalized.isEmpty else { return }
        guard !characterIds.isEmpty else { return }

        try dbQueue?.write { db in
            // Check if a tag with this name already exists (case-insensitive)
            // If so, use the existing casing to maintain consistency
            let existingTag = try String.fetchOne(db, sql: """
                SELECT tag FROM character_custom_tags
                WHERE tag = ? COLLATE NOCASE
                LIMIT 1
            """, arguments: [normalized])
            
            let tagToUse = existingTag ?? normalized
            
            for id in characterIds {
                try db.execute(
                    sql: """
                        INSERT OR IGNORE INTO character_custom_tags
                        (characterId, tag, createdAt)
                        VALUES (?, ?, ?)
                    """,
                    arguments: [id, tagToUse, Date()]
                )
            }
        }

        NotificationCenter.default.post(name: .customTagsChanged, object: nil)
    }

    /// Remove a custom tag from characters
    public func removeCustomTag(_ tag: String, from characterIds: [String]) throws {
        let normalized = normalizeTag(tag)
        guard !normalized.isEmpty else { return }
        guard !characterIds.isEmpty else { return }

        try dbQueue?.write { db in
            let placeholders = Array(repeating: "?", count: characterIds.count).joined(separator: ",")
            let sql = """
                DELETE FROM character_custom_tags
                WHERE tag = ? COLLATE NOCASE
                  AND characterId IN (\(placeholders))
            """
            var args: [DatabaseValueConvertible] = [normalized]
            for id in characterIds {
                args.append(id)
            }
            try db.execute(sql: sql, arguments: StatementArguments(args))
        }

        NotificationCenter.default.post(name: .customTagsChanged, object: nil)
    }

    /// Rename a custom tag (affects all characters)
    public func renameCustomTag(_ tag: String, to newTag: String) throws {
        let normalizedOld = normalizeTag(tag)
        let normalizedNew = normalizeTag(newTag)
        guard !normalizedOld.isEmpty, !normalizedNew.isEmpty else { return }
        guard normalizedOld.caseInsensitiveCompare(normalizedNew) != .orderedSame else { return }

        try dbQueue?.write { db in
            try db.execute(
                sql: """
                    INSERT OR IGNORE INTO character_custom_tags
                    (characterId, tag, createdAt)
                    SELECT characterId, ?, createdAt
                    FROM character_custom_tags
                    WHERE tag = ? COLLATE NOCASE
                """,
                arguments: [normalizedNew, normalizedOld]
            )
            try db.execute(
                sql: """
                    DELETE FROM character_custom_tags
                    WHERE tag = ? COLLATE NOCASE
                """,
                arguments: [normalizedOld]
            )
        }

        NotificationCenter.default.post(name: .customTagsChanged, object: nil)
    }

    /// Delete a custom tag entirely
    public func deleteCustomTag(_ tag: String) throws {
        let normalized = normalizeTag(tag)
        guard !normalized.isEmpty else { return }

        try dbQueue?.write { db in
            try db.execute(
                sql: """
                    DELETE FROM character_custom_tags
                    WHERE tag = ? COLLATE NOCASE
                """,
                arguments: [normalized]
            )
        }

        NotificationCenter.default.post(name: .customTagsChanged, object: nil)
    }
    
    // MARK: - Scraped Metadata Operations
    
    /// Store metadata scraped from browser extension
    public func storeScrapedMetadata(_ metadata: ScrapedMetadata) throws {
        try dbQueue?.write { db in
            try metadata.insert(db)
        }
    }
    
    /// Get scraped metadata for a character
    public func scrapedMetadata(for characterId: String) throws -> ScrapedMetadata? {
        try dbQueue?.read { db in
            try ScrapedMetadata
                .filter(Column("characterId") == characterId)
                .order(Column("scrapedAt").desc)
                .fetchOne(db)
        }
    }
    
    /// Delete scraped metadata for a character
    public func deleteScrapedMetadata(for characterId: String) throws {
        try dbQueue?.write { db in
            try ScrapedMetadata
                .filter(Column("characterId") == characterId)
                .deleteAll(db)
        }
    }
    
    // MARK: - Utility
    
    /// Check if database is initialized
    public var isInitialized: Bool {
        dbQueue != nil
    }
    
    /// Close database connection
    public func close() {
        dbQueue = nil
    }
}

public extension Notification.Name {
    static let customTagsChanged = Notification.Name("CustomTagsChanged")
}
