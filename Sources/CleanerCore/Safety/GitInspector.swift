import Foundation

public struct GitFacts: Sendable, Equatable {
    public var repoRoot: String
    /// `git check-ignore` says the path is ignored.
    public var ignored: Bool
    /// Some files inside the path are tracked by git (even if the folder is ignored, files can be force-added).
    public var hasTrackedFiles: Bool
    /// The repository has uncommitted changes.
    public var dirty: Bool
    public var lastCommit: Date?
}

/// Answers git questions about candidate paths. All commands use `--no-optional-locks`:
/// a plain `git status` refreshes and rewrites `.git/index`, which would bump its modification
/// time and make every scanned project look "recently active".
public actor GitInspector {
    private let git: String?
    private let stopAt: String
    private var rootCache: [String: String?] = [:]
    private var dirtyCache: [String: Bool] = [:]
    private var commitCache: [String: Date?] = [:]

    public init(home: URL) {
        self.git = ShellRunner.which("git")
        self.stopAt = Paths.real(home.path)
    }

    public var isAvailable: Bool { git != nil }

    /// Nearest enclosing repository root for `dir`, or nil.
    public func repoRoot(containing path: String) -> String? {
        var dir = (path as NSString).deletingLastPathComponent
        var visited: [String] = []
        while dir.count > 1 {
            if let cached = rootCache[dir] {
                for v in visited { rootCache[v] = cached }
                return cached
            }
            visited.append(dir)
            if DirectorySizer.exists(dir + "/.git") {
                for v in visited { rootCache[v] = dir }
                return dir
            }
            if dir == stopAt { break }
            dir = (dir as NSString).deletingLastPathComponent
        }
        for v in visited { rootCache[v] = .some(nil) }
        return nil
    }

    public func facts(for rawPath: String) async -> GitFacts? {
        let path = Paths.realParent(rawPath)
        guard let git, let root = repoRoot(containing: path) else { return nil }
        let rel = String(path.dropFirst(root.count + 1))
        guard !rel.isEmpty else { return nil }

        let ignore = await ShellRunner.runAsync(git, ["--no-optional-locks", "-C", root, "check-ignore", "-q", "--", rel], timeout: 10)
        // Exit 0 = ignored, 1 = not ignored, anything else = error (treat as not ignored, i.e. cautious).
        let ignored = ignore.status == 0

        let tracked = await ShellRunner.runAsync(git, ["--no-optional-locks", "-C", root, "ls-files", "-z", "--", rel], timeout: 20)
        let hasTracked = !tracked.ok || !tracked.stdout.isEmpty

        return GitFacts(repoRoot: root, ignored: ignored, hasTrackedFiles: hasTracked,
                        dirty: await isDirty(root), lastCommit: await lastCommit(root))
    }

    public func isDirty(_ root: String) async -> Bool {
        if let c = dirtyCache[root] { return c }
        guard let git else { return false }
        let r = await ShellRunner.runAsync(git, ["--no-optional-locks", "-C", root, "status", "--porcelain", "--ignore-submodules"], timeout: 20)
        // If status fails or times out, assume dirty: being wrong in that direction is harmless.
        let dirty = !r.ok || !r.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        dirtyCache[root] = dirty
        return dirty
    }

    public func lastCommit(_ root: String) async -> Date? {
        if let c = commitCache[root] { return c }
        guard let git else { return nil }
        let r = await ShellRunner.runAsync(git, ["--no-optional-locks", "-C", root, "log", "-1", "--format=%ct"], timeout: 10)
        let date = TimeInterval(r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)).map { Date(timeIntervalSince1970: $0) }
        commitCache[root] = date
        return date
    }
}
