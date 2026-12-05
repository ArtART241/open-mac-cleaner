import Foundation

/// A shell command the executor may run instead of touching files directly
/// (used for Docker and Homebrew, whose data must not be deleted behind their back).
public struct ShellCommand: Codable, Sendable, Hashable {
    public var executable: String
    public var arguments: [String]

    public init(_ executable: String, _ arguments: [String]) {
        self.executable = executable
        self.arguments = arguments
    }

    public var display: String {
        ([URL(fileURLWithPath: executable).lastPathComponent] + arguments).joined(separator: " ")
    }
}

/// One file or folder an item will act on, with the state it had at scan time.
/// The executor compares the stored modification date before acting, so anything
/// that changed since the scan is skipped instead of deleted.
public struct Target: Codable, Sendable, Hashable {
    public var path: String
    public var size: Int64
    public var modified: Date?

    public init(path: String, size: Int64, modified: Date?) {
        self.path = path
        self.size = size
        self.modified = modified
    }

    public var url: URL { URL(fileURLWithPath: path) }
}

public enum CleanupAction: Codable, Sendable, Hashable {
    /// Move the targets to the Trash (or delete directly for regenerable items when enabled).
    case files
    /// Run a command; targets are informational only.
    case command(ShellCommand)
}

public struct CleanupItem: Identifiable, Codable, Sendable, Hashable {
    public var id: String
    public var title: String
    /// Secondary line, usually the path or the owning project.
    public var subtitle: String
    public var category: ItemCategory
    public var verdict: Verdict
    public var reasons: [Reason]
    /// How to get it back if needed ("npm install").
    public var rebuildHint: String?
    /// True when the content is a cache/build output that tools recreate on demand.
    public var regenerable: Bool
    public var targets: [Target]
    public var action: CleanupAction
    /// Size in bytes. For commands this is an estimate.
    public var size: Int64
    /// Most recent modification of anything inside the item, if known.
    public var lastModified: Date?
    /// Project folder the item belongs to, used to re-check running processes before cleaning.
    public var projectRoot: String?
    /// The rule that produced the item, for debugging and the CLI.
    public var ruleID: String

    public init(id: String, title: String, subtitle: String, category: ItemCategory, verdict: Verdict,
                reasons: [Reason], rebuildHint: String? = nil, regenerable: Bool,
                targets: [Target], action: CleanupAction = .files, size: Int64,
                lastModified: Date? = nil, projectRoot: String? = nil, ruleID: String) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.category = category
        self.verdict = verdict
        self.reasons = reasons
        self.rebuildHint = rebuildHint
        self.regenerable = regenerable
        self.targets = targets
        self.action = action
        self.size = size
        self.lastModified = lastModified
        self.projectRoot = projectRoot
        self.ruleID = ruleID
    }

    public var isCommand: Bool {
        if case .command = action { return true }
        return false
    }
}

/// A message about a whole category ("Docker is not running").
public struct CategoryNote: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable { case info, warning }
    public var kind: Kind
    public var text: String
    public init(_ kind: Kind, _ text: String) {
        self.kind = kind
        self.text = text
    }
}
