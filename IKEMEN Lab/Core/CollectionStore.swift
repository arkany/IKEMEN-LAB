import Foundation
import Combine
import AppKit

// MARK: - Notifications

extension Notification.Name {
    static let collectionActivated = Notification.Name("collectionActivated")
}

// MARK: - CollectionStore

/// Manages persistence and retrieval of collections
class CollectionStore: ObservableObject {
    static let shared = CollectionStore()
    
    @Published private(set) var collections: [Collection] = []
    @Published private(set) var activeCollectionId: UUID?
    
    private let collectionsDirectory: URL
    private let activeCollectionKey = "activeCollectionId"
    private let evaluator = SmartCollectionEvaluator()
    private var contentChangedObserver: NSObjectProtocol?
    
    private init() {
        // ~/Library/Application Support/IKEMEN Lab/collections/
        let base = AppSettings.isRunningTests
            ? FileManager.default.temporaryDirectory.appendingPathComponent("IKEMEN Lab Tests \(UUID().uuidString)")
            : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        collectionsDirectory = base.appendingPathComponent("IKEMEN Lab/collections", isDirectory: true)
        
        // Create directory if needed
        try? FileManager.default.createDirectory(at: collectionsDirectory, withIntermediateDirectories: true)
        
        // Load collections
        loadActiveCollectionId()
        loadCollections()
        
        // Ensure default collection exists
        ensureDefaultCollection()
        
        // Observe content changes to refresh smart collections
        contentChangedObserver = NotificationCenter.default.addObserver(
            forName: .contentChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshSmartCollections()
        }
    }
    
    // MARK: - Public API
    
    /// Get collection by ID
    func collection(withId id: UUID) -> Collection? {
        collections.first { $0.id == id }
    }
    
    /// Get the currently active collection
    var activeCollection: Collection? {
        guard let id = activeCollectionId else { return nil }
        return collection(withId: id)
    }
    
    /// Create a new collection
    func createCollection(name: String, icon: String = "folder.fill") -> Collection {
        let collection = Collection(name: name, icon: icon)
        collections.append(collection)
        save(collection)
        return collection
    }
    
    /// Update an existing collection
    func update(_ collection: Collection) {
        var updated = collection
        updated.modifiedAt = Date()
        
        if let index = collections.firstIndex(where: { $0.id == collection.id }) {
            collections[index] = updated
        }
        save(updated)
    }
    
    /// Delete a collection (cannot delete default)
    /// Also moves fonts and sounds that only this collection uses to the Trash
    func delete(_ collection: Collection) {
        guard !collection.isDefault else { return }
        
        deleteAssociatedAssets(for: collection)
        
        collections.removeAll { $0.id == collection.id }
        
        let fileURL = collectionsDirectory.appendingPathComponent("\(collection.id.uuidString).json")
        try? FileManager.default.removeItem(at: fileURL)
        
        // If deleted collection was active, switch to default
        if activeCollectionId == collection.id {
            if let defaultCollection = collections.first(where: { $0.isDefault }) {
                setActive(defaultCollection)
            }
        }
    }
    
    /// Move a collection's fonts and sounds to the Trash, except those another collection uses
    private func deleteAssociatedAssets(for collection: Collection) {
        guard let workingDir = AppSettings.shared.ikemenGOPath else { return }
        
        let others = collections.filter { $0.id != collection.id }
        let fonts = Set(collection.fonts).subtracting(others.flatMap(\.fonts)).map { "font/\($0)" }
        let sounds = Set(collection.sounds).subtracting(others.flatMap(\.sounds)).map { "sound/\($0)" }
        for path in fonts + sounds {
            let url = workingDir.appendingPathComponent(path)
            if FileManager.default.fileExists(atPath: url.path) {
                try? FileTrash.moveToTrash(url)
            }
        }
    }
    
    /// Set a collection as active (generates select.def)
    func setActive(_ collection: Collection) {
        // The default roster is edited in place while it's active, so there is
        // nothing to generate. Rewriting it would discard the user's own changes.
        if collection.isDefault && activeCollectionId == collection.id { return }
        
        markActive(collection)
        
        // Notify that we need to generate select.def
        NotificationCenter.default.post(name: .collectionActivated, object: collection)
    }
    
    /// Record that the main roster is back in place, after restoring a backup
    func markMainRosterActive() {
        if let defaultCollection = collections.first(where: { $0.isDefault }) {
            markActive(defaultCollection)
        }
    }
    
    /// Record a collection as active without touching select.def
    private func markActive(_ collection: Collection) {
        // Update all collections: mark this one as active, others as inactive
        for i in 0..<collections.count {
            let wasActive = collections[i].isActive
            let shouldBeActive = (collections[i].id == collection.id)
            
            if wasActive != shouldBeActive {
                collections[i].isActive = shouldBeActive
                save(collections[i])
            }
        }
        
        activeCollectionId = collection.id
        AppSettings.store.set(collection.id.uuidString, forKey: activeCollectionKey)
    }
    
    // MARK: - Characters
    
    /// Add a character to a collection
    func addCharacter(folder: String, def: String? = nil, to collectionId: UUID) {
        guard var collection = collection(withId: collectionId) else { return }
        
        // Don't add duplicates
        guard !collection.characters.contains(where: { $0.characterFolder == folder }) else { return }
        
        collection.characters.append(.character(folder: folder, def: def))
        update(collection)
    }
    
    /// Remove a character from a collection
    func removeCharacter(entryId: UUID, from collectionId: UUID) {
        guard var collection = collection(withId: collectionId) else { return }
        collection.characters.removeAll { $0.id == entryId }
        update(collection)
    }
    
    /// Reorder characters in a collection
    func reorderCharacters(in collectionId: UUID, from sourceIndex: Int, to destinationIndex: Int) {
        guard var collection = collection(withId: collectionId) else { return }
        let entry = collection.characters.remove(at: sourceIndex)
        collection.characters.insert(entry, at: destinationIndex)
        update(collection)
    }
    
    /// Add a randomselect placeholder
    func addRandomSelect(to collectionId: UUID) {
        guard var collection = collection(withId: collectionId) else { return }
        collection.characters.append(.randomSelect())
        update(collection)
    }
    
    /// Add an empty slot for grid spacing
    func addEmptySlot(to collectionId: UUID) {
        guard var collection = collection(withId: collectionId) else { return }
        collection.characters.append(.emptySlot())
        update(collection)
    }
    
    // MARK: - Stages
    
    /// Add a stage to a collection
    func addStage(folder: String, to collectionId: UUID) {
        guard var collection = collection(withId: collectionId) else { return }
        guard !collection.stages.contains(folder) else { return }
        collection.stages.append(folder)
        update(collection)
    }
    
    /// Remove a stage from a collection
    func removeStage(folder: String, from collectionId: UUID) {
        guard var collection = collection(withId: collectionId) else { return }
        collection.stages.removeAll { $0 == folder }
        update(collection)
    }
    
    // MARK: - Smart Collections
    
    /// Create a smart collection with filter rules
    func createSmartCollection(name: String, icon: String = "sparkles", rules: [FilterRule], ruleOperator: RuleOperator = .all, includeCharacters: Bool = true, includeStages: Bool = false) -> Collection {
        var collection = Collection(name: name, icon: icon)
        collection.isSmartCollection = true
        collection.smartRules = rules
        collection.smartRuleOperator = ruleOperator
        collection.includeCharacters = includeCharacters
        collection.includeStages = includeStages
        
        collections.append(collection)
        save(collection)
        
        // Immediately evaluate to populate content
        refreshSmartCollection(collection)
        
        return collection
    }
    
    /// Refresh all smart collections by re-evaluating their rules
    func refreshSmartCollections() {
        let smartCollections = collections.filter { $0.isSmartCollection }
        
        for collection in smartCollections {
            refreshSmartCollection(collection)
        }
    }
    
    /// Refresh a specific smart collection
    private func refreshSmartCollection(_ collection: Collection) {
        // Without the library's database, no rule matches anything
        guard collection.isSmartCollection, MetadataStore.shared.isInitialized else { return }
        
        let result = evaluator.evaluate(collection)
        
        guard collection.characters.map(\.characterFolder) != result.characters || collection.stages != result.stages else { return }
        
        var updated = collection
        updated.characters = result.characters.map { .character(folder: $0) }
        updated.stages = result.stages
        updated.modifiedAt = Date()
        
        if let index = collections.firstIndex(where: { $0.id == collection.id }) {
            collections[index] = updated
        }
        
        save(updated)
    }
    
    // MARK: - Sync with Library
    
    /// Bring the default collection in step with the library
    func syncDefaultCollection(characters: [(folder: String, def: String?)], stages: [String]) {
        guard var defaultCollection = collections.first(where: { $0.isDefault }) else { return }
        
        let current = defaultCollection.characters.map { "\($0.characterFolder ?? "")/\($0.defFile ?? "")" }
        guard current != characters.map({ "\($0.folder)/\($0.def ?? "")" }) || defaultCollection.stages != stages else { return }
        
        defaultCollection.characters = characters.map { RosterEntry.character(folder: $0.folder, def: $0.def) }
        defaultCollection.stages = stages
        update(defaultCollection)
    }
    
    /// Follow a character to its new folder name
    func renameCharacter(from oldFolder: String, to newFolder: String) {
        for var collection in collections {
            var isChanged = false
            for index in collection.characters.indices
            where collection.characters[index].characterFolder?.lowercased() == oldFolder.lowercased() {
                collection.characters[index].characterFolder = newFolder
                isChanged = true
            }
            if isChanged { update(collection) }
        }
    }
    
    // MARK: - Private
    
    private func loadCollections() {
        let fileManager = FileManager.default
        guard let files = try? fileManager.contentsOfDirectory(at: collectionsDirectory, includingPropertiesForKeys: nil) else { return }
        
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        
        let saved = files
            .filter { $0.pathExtension == "json" }
            .compactMap { url -> Collection? in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return try? decoder.decode(Collection.self, from: data)
            }
            .sorted { $0.createdAt < $1.createdAt }
        
        collections = Self.withSingleDefault(saved, activeId: activeCollectionId).map {
            var collection = $0
            collection.isActive = collection.id == activeCollectionId
            return collection
        }
    }
    
    /// Earlier versions could leave several default collections behind. They all mirror the library,
    /// so show the active or latest one. The others' files stay where they are.
    static func withSingleDefault(_ collections: [Collection], activeId: UUID?) -> [Collection] {
        let defaults = collections.filter(\.isDefault)
        let kept = defaults.first { $0.id == activeId } ?? defaults.max { $0.modifiedAt < $1.modifiedAt }
        return collections.filter { !$0.isDefault || $0.id == kept?.id }
    }
    
    private func loadActiveCollectionId() {
        if let idString = AppSettings.store.string(forKey: activeCollectionKey),
           let id = UUID(uuidString: idString) {
            activeCollectionId = id
        }
    }
    
    private func save(_ collection: Collection) {
        let fileURL = collectionsDirectory.appendingPathComponent("\(collection.id.uuidString).json")
        
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        
        if let data = try? encoder.encode(collection) {
            try? data.write(to: fileURL)
        }
    }
    
    private func ensureDefaultCollection() {
        // Check if default collection exists
        if !collections.contains(where: { $0.isDefault }) {
            var defaultCollection = Collection(name: "All Characters", icon: "square.grid.3x3.fill")
            defaultCollection.isDefault = true
            
            // Populate with all characters from library
            // This will be done by EmulatorBridge when it loads characters
            
            collections.insert(defaultCollection, at: 0)
            save(defaultCollection)
            
            // Set as active if nothing is active, leaving the existing select.def alone
            if activeCollectionId == nil {
                markActive(defaultCollection)
            }
        }
    }
}
