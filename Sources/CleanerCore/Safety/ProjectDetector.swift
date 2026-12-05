import Foundation

public struct ProjectInfo: Sendable, Equatable {
    public var root: String
    /// Newest of: last commit, and modification times of source files near the top of the project.
    public var lastActivity: Date?
    public var activitySource: String?
}

/// Figures out when you last worked on a project — without being fooled by build output,
/// whose timestamps change every time a tool runs.
public actor ProjectDetector {
    private let git: GitInspector
    private var cache: [String: ProjectInfo] = [:]

    /// Folders whose contents don't count as "you worked on this".
    static let ignoredForActivity: Set<String> = [
        ".git", "node_modules", "target", "build", "dist", "out", ".build", ".venv", "venv", ".next", ".nuxt",
        ".gradle", ".idea", ".vscode", "DerivedData", "Pods", ".turbo", ".cache", "__pycache__", ".dart_tool",
        ".svelte-kit", ".parcel-cache", "coverage", ".mypy_cache", ".pytest_cache", ".tox", "vendor", ".angular",
        ".expo", "bin", "obj", ".terraform", ".DS_Store",
    ]

    public init(git: GitInspector) { self.git = git }

    public func info(forProjectAt root: String) async -> ProjectInfo {
        if let c = cache[root] { return c }
        var newest: Date?
        var source: String?

        if let repo = await git.repoRoot(containing: root + "/x"),
           let commit = await git.lastCommit(repo) {
            newest = commit
            source = "last commit"
        }
        if let (date, file) = Self.newestSourceFile(in: root), date > (newest ?? .distantPast) {
            newest = date
            source = file
        }
        let info = ProjectInfo(root: root, lastActivity: newest, activitySource: source)
        cache[root] = info
        return info
    }

    /// Breadth-first, depth ≤ 3, at most 4 000 entries: enough to notice recent edits
    /// without crawling huge monorepos.
    static func newestSourceFile(in root: String) -> (Date, String)? {
        let fm = FileManager.default
        var queue: [(String, Int)] = [(root, 0)]
        var best: (Date, String)?
        var budget = 4000
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey, .isSymbolicLinkKey]
        while !queue.isEmpty, budget > 0 {
            let (dir, depth) = queue.removeFirst()
            guard let entries = try? fm.contentsOfDirectory(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: keys) else { continue }
            for e in entries {
                budget -= 1
                if budget <= 0 { break }
                let name = e.lastPathComponent
                if ignoredForActivity.contains(name) { continue }
                guard let v = try? e.resourceValues(forKeys: Set(keys)), v.isSymbolicLink != true else { continue }
                if v.isDirectory == true {
                    if depth < 3 { queue.append((e.path, depth + 1)) }
                } else if let m = v.contentModificationDate, m > (best?.0 ?? .distantPast) {
                    best = (m, String(e.path.dropFirst(root.count + 1)))
                }
            }
        }
        return best
    }
}
