import Foundation
import Testing
@testable import CleanerCore

@Suite("Path guard")
struct PathGuardTests {
    @Test func protectsSecretsAndSystem() throws {
        let fx = try Fixture()
        let g = PathGuard(home: fx.home)
        let h = fx.home.path
        #expect(g.check(h) != .allowed)
        #expect(g.check(h + "/.ssh/id_rsa") != .allowed)
        #expect(g.check(h + "/.aws") != .allowed)
        #expect(g.check(h + "/projects/app/.env") != .allowed)
        #expect(g.check(h + "/projects/app/.env.local") != .allowed)
        #expect(g.check(h + "/projects/app/certs/server.pem") != .allowed)
        #expect(g.check(h + "/projects/app/.git/objects") != .allowed)
        #expect(g.check(h + "/Documents") != .allowed)
        #expect(g.check(h + "/Library/Mobile Documents/x") != .allowed)
        #expect(g.check("/System/Library") != .allowed)
        #expect(g.check("/usr/local/bin/x") != .allowed)
        #expect(g.check(h + "/projects/app/node_modules") == .allowed)
    }

    @Test func gitRepositoryRootIsProtected() throws {
        let fx = try Fixture()
        try fx.dir("projects/repo/.git")
        #expect(PathGuard(home: fx.home).check(fx.home.path + "/projects/repo") != .allowed)
    }

    @Test func symlinkedParentCannotEscapeHome() throws {
        let fx = try Fixture()
        // ~/escape -> /usr ; "~/escape/bin" really is /usr/bin
        try FileManager.default.createSymbolicLink(atPath: fx.home.path + "/escape", withDestinationPath: "/usr")
        #expect(PathGuard(home: fx.home).check(fx.home.path + "/escape/bin") != .allowed)
    }

    @Test func symlinkItselfIsJudgedAsTheLink() throws {
        let fx = try Fixture()
        try fx.dir("projects")
        // The link lives in home; removing it removes only the link, never /usr.
        try FileManager.default.createSymbolicLink(atPath: fx.home.path + "/projects/link", withDestinationPath: "/usr")
        #expect(PathGuard(home: fx.home).check(fx.home.path + "/projects/link") == .allowed)
    }

    @Test func userExclusionsWin() throws {
        let fx = try Fixture()
        let g = PathGuard(home: fx.home, exclusions: [fx.home.path + "/projects/keep"])
        #expect(g.check(fx.home.path + "/projects/keep/node_modules") == .protected("You excluded this path"))
    }
}

@Suite("Safety pipeline on real git fixtures")
struct PipelineTests {
    @Test func inactiveIgnoredNodeModulesIsSafe() async throws {
        let fx = try Fixture()
        try fx.nodeProject("old", ageDays: 90)
        let items = await fx.scan()
        let nm = try #require(items.first { $0.title == "old › node_modules" })
        #expect(nm.verdict == .safe)
        #expect(nm.reasons.contains { $0.text.contains("Ignored by git") })
    }

    @Test func recentlyActiveProjectNeedsReview() async throws {
        let fx = try Fixture()
        try fx.nodeProject("fresh", ageDays: 90)
        try fx.file("projects/fresh/index.js") // edited just now
        let nm = try #require(await fx.scan().first { $0.title == "fresh › node_modules" })
        #expect(nm.verdict == .review)
        #expect(nm.reasons.contains { $0.tone == .caution && $0.text.contains("worked on this project") })
    }

    @Test func notIgnoredBuildFolderNeedsReview() async throws {
        let fx = try Fixture()
        try fx.nodeProject("web", ageDays: 90, ignore: ["node_modules/"], extraDirs: ["dist"])
        // dist/ is committed (not ignored) → tracked files → protected
        let dist = try #require(await fx.scan().first { $0.title == "web › dist" })
        #expect(dist.verdict == .protected)
    }

    @Test func untrackedNotIgnoredBuildFolderNeedsReview() async throws {
        let fx = try Fixture()
        try fx.nodeProject("web2", ageDays: 90)
        try fx.file("projects/web2/build/out.bin", bytes: 2 << 20, ageDays: 90)
        try fx.age("projects/web2/build", days: 90)
        let build = try #require(await fx.scan().first { $0.title == "web2 › build" })
        #expect(build.verdict == .review)
        #expect(build.reasons.contains { $0.text.contains("Not ignored by git") })
    }

    @Test func ignoredAmbiguousFolderInInactiveProjectBecomesSafe() async throws {
        let fx = try Fixture()
        try fx.nodeProject("lib", ageDays: 90, ignore: ["node_modules/", "dist/"])
        try fx.file("projects/lib/dist/bundle.js", bytes: 2 << 20, ageDays: 90)
        try fx.age("projects/lib/dist", days: 90)
        let dist = try #require(await fx.scan().first { $0.title == "lib › dist" })
        #expect(dist.verdict == .safe)
    }

    @Test func runningProcessInProjectForcesReview() async throws {
        let fx = try Fixture()
        try fx.nodeProject("served", ageDays: 90)
        let root = Paths.real(fx.projects.path) + "/served"
        let snap = ProcessSnapshot(processes: [RunningProcess(pid: 4242, name: "node", cwd: root)],
                                   runningBundleIDs: [], runningAppNames: [])
        let nm = try #require(await fx.scan(processes: snap).first { $0.title == "served › node_modules" })
        #expect(nm.verdict == .review)
        #expect(nm.reasons.contains { $0.text.contains("node") })
    }

    @Test func dirtyRepoIsOnlyANote() async throws {
        let fx = try Fixture()
        try fx.nodeProject("dirty", ageDays: 90)
        try "changed".write(to: fx.projects.appendingPathComponent("dirty/index.js"), atomically: true, encoding: .utf8)
        try fx.age("projects/dirty/index.js", days: 90)
        let nm = try #require(await fx.scan().first { $0.title == "dirty › node_modules" })
        #expect(nm.verdict == .safe)
        #expect(nm.reasons.contains { $0.text.contains("uncommitted changes") })
    }

    @Test func orphanedNodeModulesNeedsReview() async throws {
        let fx = try Fixture()
        try fx.file("projects/stray/node_modules/x/big.bin", bytes: 2 << 20, ageDays: 90)
        let nm = try #require(await fx.scan().first { $0.title == "stray › node_modules" })
        #expect(nm.verdict == .review)
    }

    @Test func tinyArtifactsAreIgnored() async throws {
        let fx = try Fixture()
        try fx.file("projects/small/package.json", ageDays: 90)
        try fx.file("projects/small/node_modules/a.js", bytes: 10, ageDays: 90)
        #expect(await fx.scan().isEmpty)
    }

    @Test func scanningDoesNotTouchGitIndex() async throws {
        let fx = try Fixture()
        try fx.nodeProject("idx", ageDays: 90)
        try fx.age("projects/idx/.git/index", days: 90)
        let before = DirectorySizer.ownModification(fx.projects.path + "/idx/.git/index")
        _ = await fx.scan()
        #expect(DirectorySizer.ownModification(fx.projects.path + "/idx/.git/index") == before)
    }
}

@Suite("Executor")
struct ExecutorTests {
    @Test func skipsItemsChangedAfterScan() async throws {
        let fx = try Fixture()
        try fx.nodeProject("p", ageDays: 90)
        let nm = try #require(await fx.scan().first { $0.title == "p › node_modules" })
        try fx.file("projects/p/node_modules/new-dep/index.js") // npm install happened
        let log = AuditLog(url: fx.home.appendingPathComponent("audit.jsonl"))
        let summary = await CleanupExecutor(context: fx.context(), log: log, deleteRegenerableDirectly: true).execute([nm])
        #expect(summary.outcomes.first?.succeeded == false)
        #expect(FileManager.default.fileExists(atPath: fx.projects.path + "/p/node_modules"))
    }

    @Test func neverActsOnProtectedItems() async throws {
        let fx = try Fixture()
        try fx.file("projects/x/.env", bytes: 10)
        var item = CleanupItem(id: "x", title: "x", subtitle: "", category: .devArtifacts, verdict: .safe, reasons: [],
                               regenerable: true, targets: [Target(path: fx.projects.path + "/x/.env", size: 10, modified: nil)],
                               size: 10, ruleID: "test")
        let log = AuditLog(url: fx.home.appendingPathComponent("audit.jsonl"))
        let ex = CleanupExecutor(context: fx.context(), log: log, deleteRegenerableDirectly: true)
        // Even an item that claims to be safe is re-checked against the denylist.
        var s = await ex.execute([item])
        #expect(s.outcomes.first?.succeeded == false)
        item.verdict = .protected
        s = await ex.execute([item])
        #expect(s.outcomes.first?.succeeded == false)
        #expect(FileManager.default.fileExists(atPath: fx.projects.path + "/x/.env"))
    }

    @Test func trashLogAndRestoreRoundTrip() async throws {
        let fx = try Fixture()
        try fx.nodeProject("r", ageDays: 90)
        let nm = try #require(await fx.scan().first { $0.title == "r › node_modules" })
        let log = AuditLog(url: fx.home.appendingPathComponent("audit.jsonl"))
        let summary = await CleanupExecutor(context: fx.context(), log: log, deleteRegenerableDirectly: false).execute([nm])
        #expect(summary.outcomes.first?.status == .trashed)
        #expect(!FileManager.default.fileExists(atPath: fx.projects.path + "/r/node_modules"))

        let entry = try #require(log.entries().first { $0.kind == .trashed })
        #expect(entry.trashPath != nil)
        try CleanupExecutor.restore(entry, log: log)
        #expect(FileManager.default.fileExists(atPath: fx.projects.path + "/r/node_modules/dep/big.bin"))
        #expect(log.entries().first?.kind == .restored)
    }
}

@Suite("Parsers and helpers")
struct HelperTests {
    @Test func versionMatching() {
        #expect(ToolCacheScanner.versionMatches(installed: "v20.11.1", requested: "20"))
        #expect(ToolCacheScanner.versionMatches(installed: "v20.11.1", requested: "v20.11"))
        #expect(!ToolCacheScanner.versionMatches(installed: "v20.11.1", requested: "2"))
        #expect(ToolCacheScanner.versionMatches(installed: "3.11.4", requested: "3.11"))
        #expect(!ToolCacheScanner.versionMatches(installed: "3.11.4", requested: "3.1"))
    }

    @Test func byteParsing() {
        #expect(ByteParser.parse("1.5GB") == 1_500_000_000)
        #expect(ByteParser.parse("512kB") == 512_000)
        #expect(ByteParser.parse("0B (virtual 1.2GB)") == 0)
        #expect(ByteParser.parse("2.3MB (45%)") == 2_300_000)
        #expect(ToolCacheScanner.parseBrewSize("==> This operation would free approximately 1.2GB of disk space.") == 1_200_000_000)
    }

    @Test func leftoverIdentifiers() {
        #expect(AppLeftoverScanner.identifier(for: "com.foo.bar.plist", location: "Preferences") == "com.foo.bar")
        #expect(AppLeftoverScanner.identifier(for: "UBF8T346G9.com.microsoft.teams", location: "Group Containers") == "com.microsoft.teams")
        #expect(AppLeftoverScanner.identifier(for: "com.apple.Safari", location: "Containers") == nil)
        #expect(AppLeftoverScanner.identifier(for: "networkserviceproxy", location: "Application Support") == nil)
        #expect(AppLeftoverScanner.identifier(for: "SomeApp", location: "Application Support") == "SomeApp")
    }

    @Test func nvmDefaultResolution() throws {
        let fx = try Fixture()
        try fx.dir(".nvm/alias/lts")
        try "lts/iron".write(to: fx.home.appendingPathComponent(".nvm/alias/default"), atomically: true, encoding: .utf8)
        try "v20.19.0".write(to: fx.home.appendingPathComponent(".nvm/alias/lts/iron"), atomically: true, encoding: .utf8)
        let d = ToolCacheScanner.resolveNVMDefault(home: fx.home.path, installed: ["v18.20.0", "v20.19.0", "v22.1.0"])
        #expect(d == "v20.19.0")
    }

    @Test func toolchainReferencedByProjectIsProtected() async throws {
        let fx = try Fixture()
        try fx.file(".nvm/versions/node/v18.20.0/bin/node", bytes: 1 << 20)
        try fx.file(".nvm/versions/node/v16.0.0/bin/node", bytes: 1 << 20)
        try fx.file(".nvm/versions/node/v22.1.0/bin/node", bytes: 1 << 20)
        try fx.file("projects/legacy/.nvmrc")
        try "18".write(to: fx.projects.appendingPathComponent("legacy/.nvmrc"), atomically: true, encoding: .utf8)
        let items = await fx.scan([.toolCaches]).filter { $0.ruleID == "nvm-version" }
        #expect(items.first { $0.title.contains("v18") }?.verdict == .protected)
        #expect(items.first { $0.title.contains("v22") }?.verdict == .protected) // newest = assumed default
        #expect(items.first { $0.title.contains("v16") }?.verdict == .review)
    }
}

@Suite("Shell runner")
struct ShellRunnerTests {
    /// Regression: blocking Swift-concurrency threads while pipe readers sat on GCD's global
    /// queue starved them, and every concurrent call hit its timeout.
    @Test func manyConcurrentCallsDontStarve() async {
        let start = Date()
        let results = await withTaskGroup(of: ShellResult.self) { g in
            for _ in 0..<40 { g.addTask { await ShellRunner.runAsync("/bin/echo", ["hi"], timeout: 10) } }
            var all: [ShellResult] = []
            for await r in g { all.append(r) }
            return all
        }
        #expect(results.allSatisfy { $0.ok && $0.stdout == "hi\n" })
        #expect(Date().timeIntervalSince(start) < 5)
    }
}

@Suite("Download hints")
struct DownloadHintTests {
    @Test func detectsExtractedArchivesAndDuplicates() throws {
        let fx = try Fixture()
        try fx.file("Downloads/Report/a.txt")
        try fx.file("Downloads/Report.zip", bytes: 100)
        try fx.file("Downloads/Slides.pptx", bytes: 4096)
        try fx.file("Downloads/Slides (1).pptx", bytes: 4096)
        let folder = fx.home.path + "/Downloads"
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: folder))
        let apps = InstalledApps()
        #expect(DownloadHints.hints(for: "Report.zip", in: folder, siblings: names, size: 100, apps: apps).first?.contains("extracted") == true)
        let dup = DownloadHints.hints(for: "Slides (1).pptx", in: folder, siblings: names,
                                      size: DirectorySizer.measure(URL(fileURLWithPath: folder + "/Slides (1).pptx")).bytes, apps: apps)
        #expect(dup.first?.contains("Duplicate") == true)
        var withApp = InstalledApps()
        withApp.names = ["windscribe"]
        #expect(DownloadHints.hints(for: "Windscribe.dmg", in: folder, siblings: names, size: 1, apps: withApp).first?.contains("installed") == true)
    }
}
