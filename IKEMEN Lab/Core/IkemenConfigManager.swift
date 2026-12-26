import Foundation

/// Manages reading and writing IKEMEN GO's config.ini file (INI format).
/// Handles video, audio, and other engine settings.
final class IkemenConfigManager {
    
    // MARK: - Singleton
    
    static let shared = IkemenConfigManager()
    
    // MARK: - Config Path
    
    /// Path to IKEMEN GO's config.ini, derived from the bridge's working directory.
    var configPath: URL? {
        IkemenBridge.shared.workingDirectory?.appendingPathComponent("save/config.ini")
    }
    
    /// A setting's value, or nil if the game has no config yet
    func value(section: String, key: String) -> String? {
        configPath.flatMap { try? GameConfigFile(contentsOf: $0) }?.value(key, in: section)
    }
    
    /// Change settings that are already in the config
    func save(_ values: [String: String], section: String) {
        guard let path = configPath, FileManager.default.fileExists(atPath: path.path) else { return }
        do {
            var config = try GameConfigFile(contentsOf: path)
            for (key, value) in values where config.value(key, in: section) != nil {
                try config.set(key, to: value, in: section)
            }
            try config.write(to: path)
        } catch {
            print("Error saving config: \(error)")
        }
    }
}
