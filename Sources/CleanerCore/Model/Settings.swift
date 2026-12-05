import Foundation

public struct CleanerSettings: Codable, Sendable, Equatable {
    /// Folders that contain your code projects. `~` is expanded.
    public var projectRoots: [String]
    /// A project touched within this many days counts as active; its build output needs review.
    public var inactivityDays: Int
    public var largeFileMinMB: Int
    public var largeFileMinAgeDays: Int
    public var logMinAgeDays: Int
    public var downloadsMinAgeDays: Int
    /// Paths (or path prefixes) that are never touched.
    public var exclusions: [String]
    /// Delete regenerable caches immediately instead of moving them to the Trash.
    public var deleteRegenerableDirectly: Bool
    public var enabledCategories: [ItemCategory]

    public init(projectRoots: [String] = ["~/projects", "~/Developer", "~/code", "~/src", "~/dev", "~/workspace", "~/repos", "~/git"],
                inactivityDays: Int = 14,
                largeFileMinMB: Int = 500,
                largeFileMinAgeDays: Int = 90,
                logMinAgeDays: Int = 30,
                downloadsMinAgeDays: Int = 90,
                exclusions: [String] = [],
                deleteRegenerableDirectly: Bool = false,
                enabledCategories: [ItemCategory] = ItemCategory.allCases) {
        self.projectRoots = projectRoots
        self.inactivityDays = inactivityDays
        self.largeFileMinMB = largeFileMinMB
        self.largeFileMinAgeDays = largeFileMinAgeDays
        self.logMinAgeDays = logMinAgeDays
        self.downloadsMinAgeDays = downloadsMinAgeDays
        self.exclusions = exclusions
        self.deleteRegenerableDirectly = deleteRegenerableDirectly
        self.enabledCategories = enabledCategories
    }

    public func expandedProjectRoots(home: URL) -> [URL] {
        projectRoots.map { Paths.expand($0, home: home) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    public func expandedExclusions(home: URL) -> [String] {
        exclusions.map { Paths.expand($0, home: home).path }
    }
}

/// Where the app keeps its own (small) data.
public enum AppPaths {
    public static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("OpenMacCleaner", isDirectory: true)
    }

    public static var settingsFile: URL { supportDirectory.appendingPathComponent("settings.json") }
    public static var auditLog: URL { supportDirectory.appendingPathComponent("audit.jsonl") }

    static func ensureSupportDirectory() throws {
        try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
    }
}

public enum SettingsStore {
    public static func load(from url: URL = AppPaths.settingsFile) -> CleanerSettings {
        guard let data = try? Data(contentsOf: url),
              let s = try? JSONDecoder().decode(CleanerSettings.self, from: data) else {
            return CleanerSettings()
        }
        return s
    }

    public static func save(_ settings: CleanerSettings, to url: URL = AppPaths.settingsFile) throws {
        try AppPaths.ensureSupportDirectory()
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(settings).write(to: url, options: .atomic)
    }
}
