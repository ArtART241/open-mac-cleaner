import Foundation

/// What a scanner found, before the safety pipeline has judged it.
public struct Candidate: Sendable {
    public var id: String
    public var title: String
    public var subtitle: String
    public var category: ItemCategory
    /// The verdict the matching rule suggests. Unknown things should use `.review`.
    public var baseVerdict: Verdict
    public var reasons: [Reason]
    public var rebuildHint: String?
    public var regenerable: Bool
    public var targets: [Target]
    public var action: CleanupAction = .files
    public var size: Int64
    public var lastModified: Date?
    public var ruleID: String

    // Which checks apply
    /// Project folder for activity and running-process checks.
    public var projectRoot: String?
    /// Run git checks (ignored? tracked? dirty?) on the single target.
    public var checkGit = false
    /// Raise to review if the project was touched recently.
    public var requireInactiveProject = false
    /// Ambiguous names (`build`, `dist`) may become Safe when git ignores them and the project is inactive.
    public var upgradeIfGitIgnored = false
    /// The app that owns this data; if it's running, the item needs review.
    public var ownerBundleID: String?
    public var ownerAppNames: [String] = []
    /// Process names that use this data (e.g. `xcodebuild` for DerivedData).
    public var blockingProcesses: [String] = []

    public init(id: String, title: String, subtitle: String, category: ItemCategory, baseVerdict: Verdict,
                reasons: [Reason] = [], rebuildHint: String? = nil, regenerable: Bool,
                targets: [Target], size: Int64, lastModified: Date? = nil, ruleID: String) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.category = category
        self.baseVerdict = baseVerdict
        self.reasons = reasons
        self.rebuildHint = rebuildHint
        self.regenerable = regenerable
        self.targets = targets
        self.size = size
        self.lastModified = lastModified
        self.ruleID = ruleID
    }
}

/// Everything a scan needs, created once per scan.
public final class ScanContext: Sendable {
    public let home: URL
    public let settings: CleanerSettings
    public let pathGuard: PathGuard
    public let git: GitInspector
    public let projects: ProjectDetector
    public let processes: ProcessSnapshot
    public let now: Date

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                settings: CleanerSettings,
                processes: ProcessSnapshot? = nil,
                now: Date = Date()) {
        self.home = home
        self.settings = settings
        let roots = settings.expandedProjectRoots(home: home)
        self.pathGuard = PathGuard(home: home, extraRoots: roots, exclusions: settings.expandedExclusions(home: home))
        let git = GitInspector(home: home)
        self.git = git
        self.projects = ProjectDetector(git: git)
        self.processes = processes ?? ProcessSnapshot.capture()
        self.now = now
    }

    public var projectRoots: [URL] { settings.expandedProjectRoots(home: home) }
    public var homePath: String { pathGuard.home }
    /// Global tools (Homebrew, Docker) are only consulted when scanning the real home folder,
    /// never for test fixtures.
    public var isRealHome: Bool { homePath == Paths.real(NSHomeDirectory()) }
}

/// Turns candidates into judged items. Checks can only make a verdict stricter, with one
/// exception: an ambiguous folder that git ignores in an inactive project is upgraded to Safe.
public enum SafetyPolicy {
    public static func evaluate(_ c: Candidate, in ctx: ScanContext) async -> CleanupItem {
        var reasons = c.reasons
        var floor: Verdict = .safe     // raised by checks
        var base = c.baseVerdict        // what the rule suggested
        func raise(_ v: Verdict, _ r: Reason) {
            floor = max(floor, v)
            reasons.append(r)
        }

        // 1. Hard denylist and path sanity.
        if case .files = c.action {
            for t in c.targets {
                if case .protected(let why) = ctx.pathGuard.check(t.path) {
                    raise(.protected, .block(why))
                    break
                }
                if DirectorySizer.isSymlink(t.path) {
                    reasons.append(.info("This is a symbolic link; only the link is removed, not what it points to"))
                }
            }
            if c.targets.contains(where: { ctx.pathGuard.isUserContent($0.path) }) {
                raise(.review, .caution("Lives in one of your personal folders"))
            }
        }
        if floor == .protected { return finish(c, .protected, reasons) }

        // 2. Git: is this really generated output?
        if c.checkGit, case .files = c.action, let path = c.targets.first?.path {
            if let f = await ctx.git.facts(for: path) {
                if f.hasTrackedFiles {
                    raise(.protected, .block("Contains files tracked by git, so it's part of your source code"))
                    return finish(c, .protected, reasons)
                } else if !f.ignored {
                    raise(.review, .caution("Not ignored by git (.gitignore), so it might contain hand-made or committed files"))
                } else {
                    reasons.append(.ok("Ignored by git (listed in .gitignore)"))
                    if c.upgradeIfGitIgnored { base = .safe }
                }
                if f.dirty {
                    reasons.append(.info("The repository has uncommitted changes. They aren't affected: only this ignored folder is removed."))
                }
            } else {
                reasons.append(.info("Not inside a git repository"))
            }
        }

        // 3. Project activity.
        if c.requireInactiveProject, let root = c.projectRoot {
            let info = await ctx.projects.info(forProjectAt: root)
            let threshold = TimeInterval(ctx.settings.inactivityDays) * 86_400
            if let last = info.lastActivity {
                let ago = Format.duration(since: last, now: ctx.now)
                if ctx.now.timeIntervalSince(last) < threshold {
                    let src = info.activitySource.map { " (\($0))" } ?? ""
                    raise(.review, .caution("You worked on this project \(ago) ago\(src)"))
                } else {
                    reasons.append(.ok("Project inactive for \(ago)"))
                }
            } else {
                raise(.review, .caution("Couldn't tell when this project was last used"))
            }
        }

        // 4. Something running inside the project (dev server, watcher, shell).
        if let root = c.projectRoot {
            let procs = ctx.processes.processes(inside: root)
            if !procs.isEmpty {
                let names = Array(Set(procs.map(\.name))).sorted().prefix(3).joined(separator: ", ")
                raise(.review, .caution("Running in this project right now: \(names)"))
            }
        }

        // 5. Owning app or tool is running.
        if let b = c.ownerBundleID, ctx.processes.isAppRunning(bundleID: b) {
            raise(.review, .caution("The app that owns this is running; quit it first so it doesn't break mid-write"))
        } else if let n = c.ownerAppNames.first(where: { ctx.processes.runningAppNames.contains($0.lowercased()) }) {
            raise(.review, .caution("\(n) is running; quit it first so it doesn't break mid-write"))
        }
        if !c.blockingProcesses.isEmpty, let p = ctx.processes.isRunning(processNamed: c.blockingProcesses) {
            raise(.review, .caution("\(p.name) (pid \(p.pid)) is running and may be using this right now"))
        }

        return finish(c, max(base, floor), reasons)
    }

    private static func finish(_ c: Candidate, _ verdict: Verdict, _ reasons: [Reason]) -> CleanupItem {
        let order: [Reason.Tone: Int] = [.block: 0, .caution: 1, .ok: 2, .info: 3]
        let sorted = reasons.enumerated().sorted {
            let a = order[$0.element.tone]!, b = order[$1.element.tone]!
            return a != b ? a < b : $0.offset < $1.offset
        }.map(\.element)
        return CleanupItem(id: c.id, title: c.title, subtitle: c.subtitle, category: c.category,
                           verdict: verdict, reasons: sorted, rebuildHint: c.rebuildHint,
                           regenerable: c.regenerable, targets: c.targets, action: c.action,
                           size: c.size, lastModified: c.lastModified, projectRoot: c.projectRoot,
                           ruleID: c.ruleID)
    }
}
