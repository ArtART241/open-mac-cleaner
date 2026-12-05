import Foundation

public struct ExecutionOutcome: Sendable, Identifiable {
    public enum Status: Sendable, Equatable {
        case trashed
        case deleted
        case commandSucceeded
        case skipped(String)
        case failed(String)
    }
    public var id: String { item.id }
    public var item: CleanupItem
    public var status: Status
    /// Bytes moved to the Trash or freed.
    public var bytes: Int64

    public var succeeded: Bool {
        switch status {
        case .trashed, .deleted, .commandSucceeded: true
        default: false
        }
    }
}

public struct ExecutionSummary: Sendable {
    public var outcomes: [ExecutionOutcome]
    public var trashedBytes: Int64 { outcomes.filter { $0.status == .trashed }.map(\.bytes).reduce(0, +) }
    public var freedBytes: Int64 { outcomes.filter { $0.status == .deleted || $0.status == .commandSucceeded }.map(\.bytes).reduce(0, +) }
    public var problems: [ExecutionOutcome] { outcomes.filter { !$0.succeeded } }
}

/// Carries out a cleanup. Before touching anything it re-checks each target, because time
/// passes between scan and click: you may have run `npm install` or started a dev server.
public struct CleanupExecutor: Sendable {
    public let context: ScanContext
    public let log: AuditLog
    public var deleteRegenerableDirectly: Bool

    public init(context: ScanContext, log: AuditLog = AuditLog(), deleteRegenerableDirectly: Bool? = nil) {
        self.context = context
        self.log = log
        self.deleteRegenerableDirectly = deleteRegenerableDirectly ?? context.settings.deleteRegenerableDirectly
    }

    public func execute(_ items: [CleanupItem], progress: (@Sendable (Int, Int, CleanupItem) -> Void)? = nil) async -> ExecutionSummary {
        var outcomes: [ExecutionOutcome] = []
        // Fresh process snapshot: something may have started since the scan.
        let processes = ProcessSnapshot.capture()
        for (i, item) in items.enumerated() {
            progress?(i, items.count, item)
            outcomes.append(await run(item, processes: processes))
        }
        return ExecutionSummary(outcomes: outcomes)
    }

    func run(_ item: CleanupItem, processes: ProcessSnapshot) async -> ExecutionOutcome {
        func outcome(_ s: ExecutionOutcome.Status, _ bytes: Int64 = 0) -> ExecutionOutcome {
            if case .skipped(let why) = s {
                log.append(AuditEntry(kind: .skipped, title: item.title, category: item.category, size: item.size,
                                      verdict: item.verdict, detail: why))
            } else if case .failed(let why) = s {
                log.append(AuditEntry(kind: .failed, title: item.title, category: item.category, size: item.size,
                                      verdict: item.verdict, detail: why))
            }
            return ExecutionOutcome(item: item, status: s, bytes: bytes)
        }

        if item.verdict == .protected { return outcome(.skipped("Protected items are never removed")) }

        if let root = item.projectRoot {
            let procs = processes.processes(inside: root)
            if !procs.isEmpty {
                return outcome(.skipped("\(procs[0].name) started running in the project after the scan"))
            }
        }

        switch item.action {
        case .command(let cmd):
            let r = await ShellRunner.runAsync(cmd)
            let detail = (r.stdout + "\n" + r.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
            log.append(AuditEntry(kind: r.ok ? .command : .failed, title: item.title, category: item.category, size: item.size,
                                  verdict: item.verdict, detail: "$ \(cmd.display)\n" + String(detail.suffix(2000))))
            return ExecutionOutcome(item: item, status: r.ok ? .commandSucceeded : .failed(r.timedOut ? "Timed out" : detail),
                                    bytes: r.ok ? item.size : 0)

        case .files:
            // Validate every target first; act only if all are still what we scanned.
            for t in item.targets {
                if let why = validate(t) { return outcome(.skipped(why)) }
            }
            let direct = deleteRegenerableDirectly && item.regenerable && item.verdict == .safe
            var bytes: Int64 = 0
            var lastError: String?
            for t in item.targets {
                do {
                    if direct {
                        try FileManager.default.removeItem(atPath: t.path)
                        log.append(AuditEntry(kind: .deleted, title: item.title, category: item.category, originalPath: t.path,
                                              size: t.size, verdict: item.verdict, detail: item.rebuildHint))
                    } else {
                        var resulting: NSURL?
                        try FileManager.default.trashItem(at: t.url, resultingItemURL: &resulting)
                        log.append(AuditEntry(kind: .trashed, title: item.title, category: item.category, originalPath: t.path,
                                              trashPath: resulting?.path, size: t.size, verdict: item.verdict,
                                              detail: item.rebuildHint))
                    }
                    bytes += t.size
                } catch {
                    lastError = error.localizedDescription
                }
            }
            if bytes == 0, let lastError { return outcome(.failed(lastError)) }
            return ExecutionOutcome(item: item, status: direct ? .deleted : .trashed, bytes: bytes)
        }
    }

    /// Returns a reason to skip, or nil if the target is still safe to act on.
    func validate(_ t: Target) -> String? {
        guard DirectorySizer.exists(t.path) else { return "No longer exists" }
        if case .protected(let why) = context.pathGuard.check(t.path) { return "Protected: \(why)" }
        if let scanned = t.modified, let now = DirectorySizer.ownModification(t.path),
           abs(now.timeIntervalSince(scanned)) > 0.000_5 {
            return "Changed since the scan; scan again to re-check it"
        }
        return nil
    }

    // MARK: Restore

    public enum RestoreError: Error, LocalizedError {
        case notInTrash, originalExists, missingInfo
        public var errorDescription: String? {
            switch self {
            case .notInTrash: "It's no longer in the Trash"
            case .originalExists: "Something already exists at the original location"
            case .missingInfo: "This entry can't be restored"
            }
        }
    }

    /// Moves a trashed item back to where it came from.
    public static func restore(_ entry: AuditEntry, log: AuditLog = AuditLog()) throws {
        guard entry.kind == .trashed, let trash = entry.trashPath, let original = entry.originalPath else { throw RestoreError.missingInfo }
        guard DirectorySizer.exists(trash) else { throw RestoreError.notInTrash }
        guard !DirectorySizer.exists(original) else { throw RestoreError.originalExists }
        let parent = (original as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
        try FileManager.default.moveItem(atPath: trash, toPath: original)
        log.append(AuditEntry(kind: .restored, title: entry.title, category: entry.category, originalPath: original,
                              trashPath: trash, size: entry.size, verdict: entry.verdict))
    }
}

/// The Trash itself. Emptying is permanent, so it's a separate, explicit action.
public enum TrashBin {
    public static func url(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent(".Trash")
    }

    public static func size() -> SizeInfo? {
        let u = url()
        guard (try? FileManager.default.contentsOfDirectory(atPath: u.path)) != nil else { return nil }
        return DirectorySizer.measure(u)
    }

    /// Permanently deletes everything in the Trash. Returns bytes freed.
    @discardableResult
    public static func empty(log: AuditLog = AuditLog()) throws -> Int64 {
        let u = url()
        let before = DirectorySizer.measure(u).bytes
        for name in try FileManager.default.contentsOfDirectory(atPath: u.path) {
            try? FileManager.default.removeItem(atPath: u.path + "/" + name)
        }
        let freed = before - DirectorySizer.measure(u).bytes
        log.append(AuditEntry(kind: .deleted, title: "Emptied the Trash", category: nil, size: freed))
        return freed
    }
}
