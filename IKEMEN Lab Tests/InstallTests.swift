import XCTest
@testable import IKEMEN_Lab

/// Installing whole downloads: layouts, duplicates, the Trash and lifebars
final class InstallTests: XCTestCase {
    
    private var folder: URL!
    private var game: URL!
    private var trashed: [String] = []
    private var originalTrash: ((URL) throws -> Void)!
    
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("InstallTests-\(UUID().uuidString)")
        game = folder.appendingPathComponent("game")
        try write("[Characters]\n\n[ExtraStages]\n", to: "game/data/select.def")
        originalTrash = FileTrash.moveToTrash
        FileTrash.moveToTrash = { [unowned self] url in
            self.trashed.append(url.lastPathComponent)
            try FileManager.default.removeItem(at: url)
        }
    }
    
    override func tearDown() {
        FileTrash.moveToTrash = originalTrash
        try? FileManager.default.removeItem(at: folder)
    }
    
    // MARK: - Helpers
    
    private func write(_ text: String, to path: String) throws {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
    
    private func read(_ path: String) throws -> String {
        try String(contentsOf: folder.appendingPathComponent(path), encoding: .utf8)
    }
    
    private func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(path).path)
    }
    
    private func character(_ name: String) -> String {
        "[Info]\nname = \"\(name)\"\n[Files]\ncmd = a.cmd\ncns = a.cns\nsprite = a.sff\nanim = a.air\n"
    }
    
    private func addCharacter(_ name: String, in path: String, def: String? = nil) throws {
        try write(character(name), to: "\(path)/\(def ?? name).def")
        for ext in ["cmd", "cns", "sff", "air"] { try write("", to: "\(path)/a.\(ext)") }
    }
    
    private func stage(_ sprite: String) -> String { "[StageInfo]\n[BGdef]\nspr = \(sprite)\n" }
    
    private let fightDef = "[Files]\nsff = fight.sff\nfightfx.air = fightfx.air\n[Lifebar]\np1.pos = 0,0\n"
    
    @discardableResult
    private func install(_ path: String, overwrite: Bool = false) throws -> InstallReport {
        try ContentInstaller.shared.install(from: folder.appendingPathComponent(path), to: game, overwrite: overwrite)
    }
    
    // MARK: - Layouts
    
    func testInstallsEveryCharacterAndStageInADownload() throws {
        try addCharacter("Ken", in: "pack/chars/Ken")
        try addCharacter("Ryu", in: "pack/chars/More/Ryu")
        try write(stage("dojo.sff"), to: "pack/stages/Dojo.def")
        try write("", to: "pack/stages/dojo.sff")
        try write("music", to: "pack/sound/dojo.mp3")
        try write("readme", to: "pack/readme.txt")
        
        let report = try install("pack")
        
        XCTAssertEqual(report.title, "Installed 2 characters, 1 stage")
        XCTAssertTrue(exists("game/chars/Ken/Ken.def"))
        XCTAssertTrue(exists("game/chars/Ryu/Ryu.def"))
        XCTAssertTrue(exists("game/stages/Dojo.def"))
        XCTAssertTrue(exists("game/sound/dojo.mp3"))
        let roster = try read("game/data/select.def")
        XCTAssertTrue(roster.contains("Ken") && roster.contains("Ryu") && roster.contains("stages/Dojo.def"))
    }
    
    func testCharacterIsNotNamedAfterItsIntro() throws {
        try write("[SceneDef]\nspr = i.sff\n", to: "Skeletor/Intro.def")
        try addCharacter("Skeletor", in: "Skeletor")
        
        let report = try install("Skeletor")
        
        XCTAssertEqual(report.items.map(\.entry), ["Skeletor"])
        XCTAssertFalse(exists("game/chars/Intro"))
    }
    
    func testReportsMissingFiles() throws {
        try write(character("Ghost"), to: "Ghost/Ghost.def")
        let report = try install("Ghost")
        XCTAssertTrue(report.warnings.contains { $0.contains("a.sff") }, report.message)
    }
    
    func testKeepsStageFolderWhenTheStageNamesIt() throws {
        try write(stage("stages/Temple/temple.sff"), to: "Temple/temple.def")
        try write("", to: "Temple/temple.sff")
        
        let report = try install("Temple")
        
        XCTAssertEqual(report.items.map(\.entry), ["Temple/temple"])
        XCTAssertTrue(exists("game/stages/Temple/temple.sff"))
        XCTAssertNil(report.problems)
    }
    
    // MARK: - Duplicates and the Trash
    
    func testDuplicateInAPackChangesNothingUntilConfirmed() throws {
        try addCharacter("Ken", in: "Ken")
        try install("Ken")
        try addCharacter("Ken", in: "pack/Ken")
        try addCharacter("Ryu", in: "pack/Ryu")
        
        XCTAssertThrowsError(try install("pack")) {
            guard case IkemenError.duplicateContent("Ken") = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertFalse(exists("game/chars/Ryu"))
        XCTAssertEqual(trashed, [])
        
        try install("pack", overwrite: true)
        XCTAssertTrue(exists("game/chars/Ryu/Ryu.def"))
        XCTAssertEqual(trashed, ["Ken"])
    }
    
    func testUpdateWithRenamedDefKeepsTheRosterEntryWorking() throws {
        try addCharacter("Ken", in: "game/chars/Ken", def: "kenold")
        try write("[Characters]\nKen/kenold.def, random, order=2\n[ExtraStages]\n", to: "game/data/select.def")
        try addCharacter("Ken", in: "new/Ken")
        
        try install("new", overwrite: true)
        
        XCTAssertTrue(try read("game/data/select.def").contains("Ken, random, order=2"))
    }
    
    func testStageNeverSilentlyReplacesAnotherStagesFile() throws {
        try write("other stage", to: "game/stages/bg.sff")
        try write("their readme", to: "game/stages/readme.txt")
        try write(stage("bg.sff"), to: "Dojo/dojo.def")
        try write("this stage", to: "Dojo/bg.sff")
        try write("my readme", to: "Dojo/readme.txt")
        
        XCTAssertThrowsError(try install("Dojo"))
        XCTAssertEqual(try read("game/stages/bg.sff"), "other stage")
        
        try install("Dojo", overwrite: true)
        XCTAssertEqual(trashed, ["bg.sff"])
        XCTAssertEqual(try read("game/stages/readme.txt"), "their readme")
    }
    
    func testFailedCopyKeepsTheOldVersion() throws {
        try write("old", to: "game/chars/Ken/Ken.def")
        XCTAssertThrowsError(try FileTrash.install(folder.appendingPathComponent("missing"),
                                                   at: game.appendingPathComponent("chars/Ken")))
        XCTAssertEqual(try read("game/chars/Ken/Ken.def"), "old")
        XCTAssertEqual(trashed, [])
    }
    
    // MARK: - Archives
    
    func testRemovesLinksFromExtractedArchives() throws {
        try write("secret", to: "outside.txt")
        try write("ok", to: "extracted/a/file.txt")
        let link = folder.appendingPathComponent("extracted/a/link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder.appendingPathComponent("outside.txt"))
        
        ArchiveExtractor.removeLinks(in: folder.appendingPathComponent("extracted"))
        
        XCTAssertFalse(exists("extracted/a/link"))
        XCTAssertTrue(exists("extracted/a/file.txt"))
        XCTAssertTrue(exists("outside.txt"))
    }
    
    #if os(macOS)
    func testOpensZipAnd7zWithTheirNamesMixedUp() throws {
        for (format, name) in [("zip", "Ken.rar"), ("7zip", "Ryu.zip")] {
            let character = String(name.dropLast(4))
            try addCharacter(character, in: "\(format)/\(character)")
            let tar = Process()
            tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            tar.arguments = ["--format", format, "-cf", folder.appendingPathComponent(name).path,
                             "-C", folder.appendingPathComponent(format).path, character]
            try tar.run()
            tar.waitUntilExit()
            XCTAssertEqual(tar.terminationStatus, 0)
            
            XCTAssertEqual(try install(name).items.map(\.entry), [character])
        }
    }
    #endif
    
    func testSaysWhenAFileIsNoArchive() throws {
        try write("<html>", to: "page.zip")
        XCTAssertThrowsError(try install("page.zip"))
    }
    
    // MARK: - Full Games
    
    func testFullGameImportsLooseStagesWithTheirFilesOnly() throws {
        try addCharacter("Ken", in: "Big_Game/chars/Ken")
        try write(stage("stages/one.sff") + "[Music]\nbgmusic = tune.mp3\n", to: "Big_Game/stages/one.def")
        try write("1", to: "Big_Game/stages/one.sff")
        try write("1", to: "Big_Game/stages/tune.mp3")
        try write("2", to: "Big_Game/stages/unrelated.sff")
        
        let manifest = FullgameImporter.shared.scanFullgamePackage(at: folder.appendingPathComponent("Big_Game"))
        XCTAssertTrue(manifest.isFullgame)
        let result = try FullgameImporter.shared.installFullgame(manifest: manifest, to: game) { _, _ in .skip }
        defer { result.collectionCreated.map { CollectionStore.shared.delete($0) } }
        
        XCTAssertEqual(result.stagesInstalled, ["one"])
        XCTAssertTrue(exists("game/stages/one.sff"))
        XCTAssertTrue(exists("game/stages/tune.mp3"))
        XCTAssertFalse(exists("game/stages/unrelated.sff"))
    }
    
    // MARK: - Lifebars
    
    func testInstallsLifebarsAndSwitchesToThem() throws {
        try write("[Files]\nselect = select.def\nfight = fight.def ; stock\nspr = system.sff\n", to: "game/data/system.def")
        try write(fightDef, to: "game/data/fight.def")
        try write(fightDef, to: "Neon Bars/data/fight.def")
        
        let report = try install("Neon Bars")
        XCTAssertEqual(report.title, "Installed lifebars: Neon Bars")
        
        let all = Lifebars.installed(in: game)
        XCTAssertEqual(all.map(\.name), ["Neon Bars", "Standard"])
        XCTAssertTrue(Lifebars.isActive(all[1], in: game))
        
        try Lifebars.activate(all[0].path, in: game)
        XCTAssertTrue(Lifebars.isActive(all[0], in: game))
        XCTAssertTrue(Lifebars.isCustomized(in: game))
        XCTAssertTrue(try read("game/data/system.def").contains("fight = Neon_Bars/fight.def ; IKEMEN Lab, was: fight.def ; stock\n"))
        
        try Lifebars.activate(nil, in: game)
        XCTAssertTrue(Lifebars.isActive(all[1], in: game))
        XCTAssertFalse(Lifebars.isCustomized(in: game))
        XCTAssertTrue(try read("game/data/system.def").contains("fight = fight.def ; stock\nspr = system.sff"))
    }
    
    func testSwitchingLifebarsBackLeavesTheFileAsItWas() throws {
        let original = "[Files]\r\nspr   = system.sff\r\nfight =  fight.def     ;Fight definition filename\r\nsnd = a.snd\r\n"
        try write(original, to: "game/data/system.def")
        for path in ["data/fight.def", "data/MMMBE/fonts/fight.def", "data/Neon/fight.def"] { try write(fightDef, to: "game/" + path) }
        XCTAssertEqual(Lifebars.installed(in: game).map(\.name).sorted(), ["MMMBE", "Neon", "Standard"])
        
        try Lifebars.activate("data/Neon/fight.def", in: game)
        try Lifebars.activate("data/MMMBE/fonts/fight.def", in: game)
        XCTAssertTrue(try read("game/data/system.def").contains("MMMBE/fonts/fight.def"))
        try Lifebars.activate(nil, in: game)
        
        XCTAssertEqual(try read("game/data/system.def"), original)
    }
    
    func testLifebarsFollowTheActiveScreenpack() throws {
        try write("[Config]\nMotif = data/big/system.def\n", to: "game/save/config.ini")
        try write("[Files]\nfight = ../mugen1/fight.def\n", to: "game/data/big/system.def")
        try write(fightDef, to: "game/data/mugen1/fight.def")
        try write(fightDef, to: "game/data/Neon/fight.def")
        
        try Lifebars.activate("data/Neon/fight.def", in: game)
        XCTAssertTrue(try read("game/data/big/system.def").contains("fight = ../Neon/fight.def ; IKEMEN Lab, was: ../mugen1/fight.def"))
        
        // Choosing the original by hand also restores the line
        try Lifebars.activate("data/mugen1/fight.def", in: game)
        XCTAssertEqual(try read("game/data/big/system.def"), "[Files]\nfight = ../mugen1/fight.def\n")
    }
    
    func testLifebarsNeverReplaceAScreenpack() throws {
        try write("[Files]\nselect = select.def\n[Title Info]\n", to: "game/data/Neon/system.def")
        try write(fightDef, to: "Neon/fight.def")
        
        let report = try install("Neon", overwrite: true)
        
        XCTAssertEqual(report.items.map(\.entry), ["Neon_Lifebars"])
        XCTAssertTrue(exists("game/data/Neon/system.def"))
        XCTAssertEqual(trashed, [])
    }
    
    // MARK: - Game Files
    
    func testActivatingAScreenpackChangesOnlyTheMotif() throws {
        try write("; Motif = old\r\n[Config]\r\nMotif = data/system.def ; screenpack\r\nVolume = 80\r\n", to: "game/save/config.ini")
        try write("", to: "game/data/big/system.def")
        try ActiveScreenpack.activate("data/big", in: game)
        XCTAssertEqual(try read("game/save/config.ini"),
                       "; Motif = old\r\n[Config]\r\nMotif = data/big/system.def ; screenpack\r\nVolume = 80\r\n")
        XCTAssertEqual(ActiveScreenpack.path(in: game), "data/big/system.def")
    }
    
    func testScreenpackActivationFailsWithoutSettings() throws {
        try write("", to: "game/data/big/system.def")
        XCTAssertThrowsError(try ActiveScreenpack.activate("data/big", in: game))
    }
    
    func testTellsShiftJISFromWestern() {
        // "カンフーマン" and "Señor Müller" in their usual encodings
        let japanese = Data([0x83, 0x4A, 0x83, 0x93, 0x83, 0x74, 0x81, 0x5B, 0x83, 0x7D, 0x83, 0x93])
        let western = Data([0x53, 0x65, 0xF1, 0x6F, 0x72, 0x20, 0x4D, 0xFC, 0x6C, 0x6C, 0x65, 0x72])
        XCTAssertTrue(GameText.looksLikeShiftJIS(japanese))
        XCTAssertFalse(GameText.looksLikeShiftJIS(western))
        XCTAssertFalse(GameText.looksLikeShiftJIS(Data("plain".utf8)))
    }
}
