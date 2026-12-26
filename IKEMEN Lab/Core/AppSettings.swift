import Foundation

/// Import mode determines how IKEMEN Lab interacts with existing content
public enum ImportMode: String, Codable {
    /// Full automation: normalize names, organize folders, manage select.def
    case freshStart = "freshStart"
    /// Read-only indexing; all modifications are opt-in and reversible
    case existingSetup = "existingSetup"
}

/// Centralized app settings using UserDefaults
/// Provides type-safe access to all MacMugen preferences
public final class AppSettings {
    
    // MARK: - Singleton
    
    public static let shared = AppSettings()
    
    /// Tests get settings and collections of their own, so they can't touch the person's
    static let isRunningTests = NSClassFromString("XCTestCase") != nil
    
    static let store: UserDefaults = isRunningTests
        ? UserDefaults(suiteName: "com.ikemenlab.tests") ?? .standard
        : .standard
    
    private let defaults = AppSettings.store
    
    private init() {
        registerDefaults()
    }
    
    // MARK: - Default Values
    
    private func registerDefaults() {
        defaults.register(defaults: [
            Keys.enablePNGStageCreation: false,
            Keys.defaultStageZoom: 1.0,
            Keys.defaultStageBoundLeft: -150,
            Keys.defaultStageBoundRight: 150,
            Keys.hasCompletedFRE: false,
            Keys.importMode: ImportMode.freshStart.rawValue,
            Keys.useLightTheme: false,
            Keys.fullgameImportEnabled: false,
        ])
    }
    
    // MARK: - Keys
    
    private enum Keys {
        static let enablePNGStageCreation = "enablePNGStageCreation"
        static let defaultStageZoom = "defaultStageZoom"
        static let defaultStageBoundLeft = "defaultStageBoundLeft"
        static let defaultStageBoundRight = "defaultStageBoundRight"
        static let hasCompletedFRE = "hasCompletedFRE"
        static let ikemenGOPath = "ikemenGOPath"
        static let importMode = "importMode"
        static let useLightTheme = "useLightTheme"
        static let fullgameImportEnabled = "fullgameImportEnabled"
    }
    
    // MARK: - First Run Experience
    
    /// Whether the user has completed the First Run Experience
    public var hasCompletedFRE: Bool {
        get { defaults.bool(forKey: Keys.hasCompletedFRE) }
        set { defaults.set(newValue, forKey: Keys.hasCompletedFRE) }
    }
    
    /// The import mode chosen during FRE (fresh start vs existing setup)
    public var importMode: ImportMode {
        get {
            guard let rawValue = defaults.string(forKey: Keys.importMode),
                  let mode = ImportMode(rawValue: rawValue) else {
                return .freshStart
            }
            return mode
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.importMode)
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }
    
    /// The user-configured IKEMEN GO installation path
    public var ikemenGOPath: URL? {
        get {
            guard let path = defaults.string(forKey: Keys.ikemenGOPath) else { return nil }
            return URL(fileURLWithPath: path)
        }
        set {
            if let url = newValue {
                defaults.set(url.path, forKey: Keys.ikemenGOPath)
            } else {
                defaults.removeObject(forKey: Keys.ikemenGOPath)
            }
        }
    }
    
    /// Check if IKEMEN GO installation is configured and valid
    public var hasValidIkemenGOInstallation: Bool {
        guard let path = ikemenGOPath else { return false }
        return Self.isIkemenGOFolder(path)
    }
    
    /// Check if a folder contains IKEMEN GO (any of its macOS builds) and its content folders
    public static func isIkemenGOFolder(_ folder: URL) -> Bool {
        let fm = FileManager.default
        func exists(_ name: String) -> Bool {
            fm.fileExists(atPath: folder.appendingPathComponent(name).path)
        }
        let engines = ["Ikemen_GO_MacOS", "Ikemen_GO_MacOSARM", "I.K.E.M.E.N-Go.app"]
        return engines.contains(where: exists) && exists("data") && exists("chars")
    }
    
    // MARK: - Advanced Features
    
    /// Whether the "Create Stage from PNG" feature is enabled
    public var enablePNGStageCreation: Bool {
        get { defaults.bool(forKey: Keys.enablePNGStageCreation) }
        set { 
            defaults.set(newValue, forKey: Keys.enablePNGStageCreation)
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }
    
    // MARK: - Stage Creation Defaults
    
    /// Default zoom level for created stages (1.0 = normal)
    public var defaultStageZoom: Double {
        get { defaults.double(forKey: Keys.defaultStageZoom) }
        set { defaults.set(newValue, forKey: Keys.defaultStageZoom) }
    }
    
    /// Default camera left bound for created stages
    public var defaultStageBoundLeft: Int {
        get { defaults.integer(forKey: Keys.defaultStageBoundLeft) }
        set { defaults.set(newValue, forKey: Keys.defaultStageBoundLeft) }
    }
    
    /// Default camera right bound for created stages
    public var defaultStageBoundRight: Int {
        get { defaults.integer(forKey: Keys.defaultStageBoundRight) }
        set { defaults.set(newValue, forKey: Keys.defaultStageBoundRight) }
    }
    
    // MARK: - Appearance
    
    /// Whether to use light theme (false = dark theme, the default)
    public var useLightTheme: Bool {
        get { defaults.bool(forKey: Keys.useLightTheme) }
        set {
            defaults.set(newValue, forKey: Keys.useLightTheme)
            NotificationCenter.default.post(name: .themeChanged, object: nil)
        }
    }
    
    // MARK: - Fullgame Import
    
    /// Whether fullgame import mode is enabled (imports entire MUGEN packages as collections)
    public var fullgameImportEnabled: Bool {
        get { defaults.bool(forKey: Keys.fullgameImportEnabled) }
        set {
            defaults.set(newValue, forKey: Keys.fullgameImportEnabled)
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
    }
}

// MARK: - Notifications

public extension Notification.Name {
    static let settingsChanged = Notification.Name("AppSettingsChanged")
    static let themeChanged = Notification.Name("AppThemeChanged")
}
