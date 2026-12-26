import Foundation

// MARK: - Notifications

extension Notification.Name {
    static let contentChanged = Notification.Name("ContentChanged")
    /// The library was scanned, and its published content and database are up to date
    static let libraryLoaded = Notification.Name("LibraryLoaded")
    static let gameStatusChanged = Notification.Name("GameStatusChanged")
}

// MARK: - Errors

/// Error types for Ikemen GO operations
enum IkemenError: LocalizedError {
    case engineNotFound
    case engineLaunchFailed(String)
    case contentNotFound(String)
    case installFailed(String)
    case invalidContent(String)
    case duplicateContent(String)
    case selectDefNotFound
    case fileWriteFailed(URL, String)
    case metadataError(String)
    
    var errorDescription: String? {
        switch self {
        case .engineNotFound:
            return "Ikemen GO engine not found"
        case .engineLaunchFailed(let reason):
            return "Failed to launch Ikemen GO: \(reason)"
        case .contentNotFound(let name):
            return "Content not found: \(name)"
        case .installFailed(let reason):
            return "Failed to install content: \(reason)"
        case .invalidContent(let reason):
            return "Invalid content: \(reason)"
        case .duplicateContent(let name):
            return "Content already exists: \(name)"
        case .selectDefNotFound:
            return "select.def not found"
        case .fileWriteFailed(let url, let reason):
            return "Failed to write \(url.lastPathComponent): \(reason)"
        case .metadataError(let reason):
            return "Metadata error: \(reason)"
        }
    }
    
    var recoverySuggestion: String? {
        switch self {
        case .engineNotFound:
            return "Make sure Ikemen GO is bundled with the application."
        case .engineLaunchFailed:
            return "Try restarting the application."
        case .contentNotFound:
            return "Check that the content files exist in the content directory."
        case .installFailed:
            return "Make sure you have write permissions and enough disk space."
        case .invalidContent:
            return "The content file may be corrupted or in an unsupported format."
        case .duplicateContent:
            return "Do you want to replace the existing content?"
        case .selectDefNotFound:
            return "Make sure a valid Ikemen GO installation is selected."
        case .fileWriteFailed:
            return "Check that you have write permissions and the disk is not full."
        case .metadataError:
            return "Try refreshing the content library."
        }
    }
}
