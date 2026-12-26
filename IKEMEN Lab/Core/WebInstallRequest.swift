import Foundation

// MARK: - URL Scheme Payload Models

/// Payload structure from browser extension
struct InstallPayload: Codable {
    let downloadUrl: String?
    let fileData: String?  // Base64-encoded file data
    let fileName: String?
    let metadata: InstallMetadata
}

/// Metadata scraped from web page
struct InstallMetadata: Codable {
    let name: String?
    let author: String?
    let version: String?
    let description: String?
    let tags: [String]?
    let sourceUrl: String
    let scrapedAt: String  // ISO 8601 date string
}

/// A request from the browser extension to install something, sent as
/// `ikemenlab://install?data={payload}`.
///
/// Any website can open such a link, so nothing in it can be trusted: the person
/// has to confirm it, and names in it never decide where files are written.
struct WebInstallRequest {
    
    enum Source {
        /// The file itself, sent by the extension
        case file(Data)
        /// An address to download the file from
        case download(URL)
    }
    
    enum RequestError: LocalizedError, Equatable {
        case invalidLink
        case nothingToInstall
        case insecureDownload
        
        var errorDescription: String? {
            switch self {
            case .invalidLink:
                return "The install link isn't valid."
            case .nothingToInstall:
                return "The install link has no file or download address."
            case .insecureDownload:
                return "IKEMEN Lab only downloads from secure (https) addresses."
            }
        }
    }
    
    let source: Source
    let fileName: String
    let metadata: InstallMetadata
    
    init(url: URL) throws {
        // queryItems are already percent-decoded
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let payloadString = components.queryItems?.first(where: { $0.name == "data" })?.value,
              let payload = try? JSONDecoder().decode(InstallPayload.self, from: Data(payloadString.utf8)) else {
            throw RequestError.invalidLink
        }
        
        if let encoded = payload.fileData, let data = Data(base64Encoded: encoded), !data.isEmpty {
            source = .file(data)
        } else if let address = payload.downloadUrl {
            guard let downloadURL = URL(string: address), downloadURL.scheme?.lowercased() == "https",
                  downloadURL.host?.isEmpty == false else {
                throw RequestError.insecureDownload
            }
            source = .download(downloadURL)
        } else {
            throw RequestError.nothingToInstall
        }
        fileName = Self.safeFileName(payload.fileName)
        metadata = payload.metadata
    }
    
    /// What to show when asking for confirmation
    var confirmationTitle: String {
        guard let name = Self.singleLine(metadata.name), !name.isEmpty else {
            return "Install content from a website?"
        }
        return "Install “\(name)” from a website?"
    }
    
    var confirmationDetail: String {
        let origin: String
        switch source {
        case .file:
            let site = URL(string: metadata.sourceUrl)?.host.map { " The link says it comes from \($0)." } ?? ""
            origin = "The file is “\(fileName)”.\(site)"
        case .download(let url):
            origin = "It will be downloaded from \(url.host ?? "an unknown site")."
        }
        return "\(origin)\n\nOnly continue if you just clicked Install to IKEMEN Lab on a site you trust."
    }
    
    // MARK: - File Names
    
    /// Reduce a name from the web to a plain file name that can't leave its folder
    static func safeFileName(_ name: String?, fallback: String = "download.zip") -> String {
        let lastPart = (name ?? "")
            .replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/", omittingEmptySubsequences: false)
            .last.map(String.init) ?? ""
        let unsafe = CharacterSet.controlCharacters.union(.newlines).union(CharacterSet(charactersIn: ":\""))
        var cleaned = String(String.UnicodeScalarView(lastPart.unicodeScalars.filter { !unsafe.contains($0) }))
            .trimmingCharacters(in: .whitespaces)
        while cleaned.hasPrefix(".") {
            cleaned.removeFirst()
        }
        guard !cleaned.isEmpty else { return fallback }
        
        // Keep the extension when shortening, since it says what the file is
        let maxLength = 120
        if cleaned.count > maxLength {
            let ext = String((cleaned as NSString).pathExtension.prefix(10))
            cleaned = String(cleaned.prefix(maxLength - ext.count - 1)) + (ext.isEmpty ? "" : ".\(ext)")
        }
        return cleaned
    }
    
    /// The file name in a Content-Disposition header, if it has one
    static func fileName(fromContentDisposition header: String) -> String? {
        guard let range = header.range(of: "filename=", options: .caseInsensitive) else { return nil }
        let rest = header[range.upperBound...]
        if rest.hasPrefix("\"") {
            return rest.dropFirst().split(separator: "\"", omittingEmptySubsequences: false).first.map(String.init)
        }
        return rest.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) }
    }
    
    /// A new, empty folder for one download, so it can't touch any other file
    static func makeDownloadFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("IKEMEN Lab Downloads", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
    
    private static func singleLine(_ text: String?) -> String? {
        guard let text = text else { return nil }
        let line = text.components(separatedBy: CharacterSet.newlines.union(.controlCharacters)).joined(separator: " ")
        return line.count > 80 ? String(line.prefix(80)) + "…" : line
    }
}
