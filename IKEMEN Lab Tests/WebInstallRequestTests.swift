import XCTest
@testable import IKEMEN_Lab

final class WebInstallRequestTests: XCTestCase {
    
    private func link(_ payload: [String: Any]) throws -> URL {
        var payload = payload
        payload["metadata"] = payload["metadata"] ?? ["sourceUrl": "https://example.com", "scrapedAt": "2026-01-01T00:00:00Z"]
        let json = String(data: try JSONSerialization.data(withJSONObject: payload), encoding: .utf8)!
        let encoded = json.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        return URL(string: "ikemenlab://install?data=\(encoded)")!
    }
    
    private let zip = Data([0x50, 0x4B, 0x03, 0x04]).base64EncodedString()
    
    func testFileNameCannotLeaveItsFolder() {
        XCTAssertEqual(WebInstallRequest.safeFileName("../../Library/LaunchAgents/evil.plist"), "evil.plist")
        XCTAssertEqual(WebInstallRequest.safeFileName("..\\..\\evil.zip"), "evil.zip")
        XCTAssertEqual(WebInstallRequest.safeFileName("/etc/hosts"), "hosts")
        XCTAssertEqual(WebInstallRequest.safeFileName(".."), "download.zip")
        XCTAssertEqual(WebInstallRequest.safeFileName("folder/"), "download.zip")
        XCTAssertEqual(WebInstallRequest.safeFileName(".zshrc"), "zshrc")
        XCTAssertEqual(WebInstallRequest.safeFileName(nil), "download.zip")
        XCTAssertEqual(WebInstallRequest.safeFileName("Kung Fu Man.zip"), "Kung Fu Man.zip")
    }
    
    func testLongFileNameKeepsItsExtension() {
        let name = WebInstallRequest.safeFileName(String(repeating: "a", count: 400) + ".rar")
        XCTAssertLessThanOrEqual(name.count, 120)
        XCTAssertTrue(name.hasSuffix(".rar"))
    }
    
    func testLinkWithTraversalNameIsMadeSafe() throws {
        let request = try WebInstallRequest(url: link(["fileData": zip, "fileName": "../../../.zshrc"]))
        XCTAssertEqual(request.fileName, "zshrc")
        guard case .file(let data) = request.source else { return XCTFail("Expected a file") }
        XCTAssertEqual(data.count, 4)
    }
    
    func testPercentSignInMetadataIsAccepted() throws {
        let metadata = ["name": "100% Ryu", "sourceUrl": "https://example.com", "scrapedAt": ""]
        let request = try WebInstallRequest(url: link(["fileData": zip, "metadata": metadata]))
        XCTAssertEqual(request.metadata.name, "100% Ryu")
        XCTAssertTrue(request.confirmationTitle.contains("100% Ryu"))
    }
    
    func testOnlySecureDownloadsAreAccepted() throws {
        for address in ["file:///etc/hosts", "http://example.com/a.zip", "ftp://example.com/a.zip", "nonsense"] {
            XCTAssertThrowsError(try WebInstallRequest(url: link(["downloadUrl": address])), address) {
                XCTAssertEqual($0 as? WebInstallRequest.RequestError, .insecureDownload)
            }
        }
        let request = try WebInstallRequest(url: link(["downloadUrl": "https://example.com/a.zip"]))
        XCTAssertTrue(request.confirmationDetail.contains("example.com"))
    }
    
    func testLinkWithoutContentIsRejected() throws {
        XCTAssertThrowsError(try WebInstallRequest(url: link([:])))
        XCTAssertThrowsError(try WebInstallRequest(url: URL(string: "ikemenlab://install")!))
    }
    
    func testContentDispositionFileName() {
        XCTAssertEqual(WebInstallRequest.fileName(fromContentDisposition: "attachment; filename=\"ryu.zip\"; size=1"), "ryu.zip")
        XCTAssertEqual(WebInstallRequest.fileName(fromContentDisposition: "attachment; filename=ryu.zip; size=1"), "ryu.zip")
        XCTAssertNil(WebInstallRequest.fileName(fromContentDisposition: "attachment"))
    }
    
    func testEachDownloadGetsItsOwnFolder() throws {
        let first = try WebInstallRequest.makeDownloadFolder()
        let second = try WebInstallRequest.makeDownloadFolder()
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: first.path), [])
    }
    
    func testRecognizesArchivesByContent() throws {
        let folder = try WebInstallRequest.makeDownloadFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let headers: [String: [UInt8]] = [
            "zip": [0x50, 0x4B, 0x03, 0x04],
            "rar": [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07],
            "7z": [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C],
            "ace": [0, 0, 0, 0, 0, 0, 0] + Array("**ACE**".utf8)
        ]
        for (name, header) in headers {
            let file = folder.appendingPathComponent(name)
            try Data(header + [UInt8](repeating: 0, count: 32)).write(to: file)
            XCTAssertTrue(ContentInstaller.shared.isArchive(file), name)
        }
        let page = folder.appendingPathComponent("page.zip")
        try Data("<!DOCTYPE html><html>".utf8).write(to: page)
        XCTAssertFalse(ContentInstaller.shared.isArchive(page))
    }
}
