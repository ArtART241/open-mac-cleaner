import Foundation
@testable import CleanerCore

/// A throwaway fake home folder with helpers to build projects inside it.
final class Fixture {
    let home: URL
    var projects: URL { home.appendingPathComponent("projects") }

    init() throws {
        let base = URL(fileURLWithPath: Paths.real(NSTemporaryDirectory()))
        home = base.appendingPathComponent("omc-test-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: home.appendingPathComponent("projects"), withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: home) }

    @discardableResult
    func file(_ rel: String, bytes: Int = 16, ageDays: Double = 0) throws -> URL {
        let url = home.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: url)
        if ageDays > 0 { try age(rel, days: ageDays) }
        return url
    }

    func dir(_ rel: String) throws {
        try FileManager.default.createDirectory(at: home.appendingPathComponent(rel), withIntermediateDirectories: true)
    }

    func age(_ rel: String, days: Double) throws {
        let date = Date().addingTimeInterval(-days * 86_400)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: home.appendingPathComponent(rel).path)
    }

    /// Runs git in a project with a fixed (old) commit date.
    func git(_ rel: String, _ args: [String], daysAgo: Double = 0) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-c", "user.email=test@example.com", "-c", "user.name=Test", "-c", "init.defaultBranch=main"] + args
        p.currentDirectoryURL = home.appendingPathComponent(rel)
        var env = ProcessInfo.processInfo.environment
        let date = "\(Int(Date().timeIntervalSince1970 - daysAgo * 86_400)) +0000"
        env["GIT_AUTHOR_DATE"] = date
        env["GIT_COMMITTER_DATE"] = date
        p.environment = env
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
    }

    /// A Node project with an ignored node_modules (2 MB) whose files are `ageDays` old.
    func nodeProject(_ name: String, ageDays: Double, ignore: [String] = ["node_modules/"], extraDirs: [String] = []) throws {
        let root = "projects/\(name)"
        try file("\(root)/package.json", ageDays: ageDays)
        try file("\(root)/index.js", ageDays: ageDays)
        try file("\(root)/.gitignore", ageDays: ageDays)
        try ignore.joined(separator: "\n").write(to: home.appendingPathComponent("\(root)/.gitignore"), atomically: true, encoding: .utf8)
        try age("\(root)/.gitignore", days: ageDays)
        try file("\(root)/node_modules/dep/big.bin", bytes: 2 << 20, ageDays: ageDays)
        for d in extraDirs { try file("\(root)/\(d)/out.bin", bytes: 2 << 20, ageDays: ageDays) }
        git(root, ["init", "-q"])
        git(root, ["add", "."], daysAgo: ageDays)
        git(root, ["commit", "-q", "-m", "init"], daysAgo: ageDays)
    }

    func context(processes: ProcessSnapshot = .empty, settings: CleanerSettings? = nil) -> ScanContext {
        var s = settings ?? CleanerSettings()
        s.projectRoots = [projects.path]
        return ScanContext(home: home, settings: s, processes: processes)
    }

    func scan(_ cats: [ItemCategory] = [.devArtifacts], processes: ProcessSnapshot = .empty) async -> [CleanupItem] {
        await ScanEngine(context: context(processes: processes)).collect(categories: cats).items
    }
}
