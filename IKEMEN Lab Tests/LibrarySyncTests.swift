import XCTest
@testable import IKEMEN_Lab

final class LibrarySyncTests: XCTestCase {
    
    private var root: URL!
    private let store = MetadataStore.shared
    
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("stages"), withIntermediateDirectories: true)
        try store.initialize(workingDir: root)
    }
    
    override func tearDownWithError() throws {
        store.close()
        try FileManager.default.removeItem(at: root)
    }
    
    @discardableResult
    private func addCharacter(_ folder: String, name: String, localcoord: String = "320,240", code: String = "") throws -> CharacterInfo {
        let directory = root.appendingPathComponent("chars/\(folder)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let def = directory.appendingPathComponent("\(folder).def")
        try "[Info]\nname = \"\(name)\"\nauthor = \"Someone\"\nlocalcoord = \(localcoord)\n[Files]\ncmd = a.cmd\nsprite = a.sff\n"
            .write(to: def, atomically: true, encoding: .utf8)
        try code.write(to: directory.appendingPathComponent("a.cmd"), atomically: true, encoding: .utf8)
        return CharacterInfo(directory: directory, defFile: def)
    }
    
    private func sync(_ characters: CharacterInfo...) throws -> [(from: String, to: String)] {
        try store.sync(characters: characters, stages: [], in: root)
    }
    
    func testTestsKeepAwayFromThePersonsSettings() {
        XCTAssertTrue(AppSettings.isRunningTests)
        XCTAssertFalse(AppSettings.store === UserDefaults.standard)
        XCTAssertEqual(CollectionStore.shared.collections.filter(\.isSmartCollection).count, 0)
    }
    
    func testCharacterAddedByHandCanBeTagged() throws {
        XCTAssertTrue(try sync(addCharacter("Ryu", name: "Ryu")).isEmpty)
        try store.assignCustomTag("Favorite", to: ["Ryu"])
        XCTAssertEqual(try store.customTags(for: "Ryu").count, 1)
    }
    
    func testTagsFollowARenamedFolder() throws {
        _ = try sync(addCharacter("Ryu", name: "Ryu"))
        try store.assignCustomTag("Favorite", to: ["Ryu"])
        try FileManager.default.removeItem(at: root.appendingPathComponent("chars/Ryu"))
        
        let renames = try sync(addCharacter("Ryu_new", name: "Ryu"))
        
        XCTAssertEqual(renames.map(\.to), ["Ryu_new"])
        XCTAssertEqual(try store.customTags(for: "Ryu_new").count, 1)
        XCTAssertNil(try store.character(id: "Ryu"))
    }
    
    func testRemovedCharacterLeavesTheDatabase() throws {
        let ken = try addCharacter("Ken", name: "Ken")
        _ = try sync(addCharacter("Ryu", name: "Ryu"), ken)
        try FileManager.default.removeItem(at: root.appendingPathComponent("chars/Ryu"))
        
        XCTAssertTrue(try sync(ken).isEmpty)
        XCTAssertEqual(try store.allCharacters().map(\.id), ["Ken"])
    }
    
    func testAmbiguousRenameIsSkipped() {
        let ryu = LibrarySync.Identity(name: "Ryu", author: "Someone")
        XCTAssertTrue(LibrarySync.renames(missing: [("Ryu", ryu)], added: [("Ryu1", ryu), ("Ryu2", ryu)]).isEmpty)
    }
    
    func testRecordsHDAndAI() throws {
        _ = try sync(
            addCharacter("Old", name: "Old", code: "; AILevel is not used\n"),
            addCharacter("New", name: "New", localcoord: "1280, 720", code: "trigger1 = AILevel > 0\n")
        )
        XCTAssertEqual(try store.character(id: "Old")?.isHD, false)
        XCTAssertEqual(try store.character(id: "Old")?.hasAI, false)
        XCTAssertEqual(try store.character(id: "New")?.isHD, true)
        XCTAssertEqual(try store.character(id: "New")?.hasAI, true)
    }
}
