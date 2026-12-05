import AppKit
import CleanerCore
import Observation
import SwiftUI
import UserNotifications

enum Route: Hashable {
    case overview
    case category(ItemCategory)
    case history
    case settings
}

struct DiskInfo {
    var name = "Macintosh HD"
    var total: Int64 = 0
    var available: Int64 = 0
    var used: Int64 { max(total - available, 0) }

    static func current() -> DiskInfo {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeLocalizedNameKey]
        guard let v = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: keys) else { return DiskInfo() }
        return DiskInfo(name: v.volumeLocalizedName ?? "Macintosh HD",
                        total: Int64(v.volumeTotalCapacity ?? 0),
                        available: v.volumeAvailableCapacityForImportantUsage ?? 0)
    }
}

@MainActor
@Observable
final class AppState {
    enum Phase: Equatable { case idle, scanning, cleaning }

    var settings: CleanerSettings {
        didSet { if settings != oldValue { try? SettingsStore.save(settings) } }
    }
    var route: Route? = .overview

    private(set) var items: [ItemCategory: [CleanupItem]] = [:]
    private(set) var notes: [ItemCategory: [CategoryNote]] = [:]
    private(set) var progress: [ItemCategory: String] = [:]
    private(set) var running: Set<ItemCategory> = []
    private(set) var phase: Phase = .idle
    private(set) var lastScan: Date?
    var selection: Set<String> = []

    var pendingReview: CleanupItem?
    var showCleanPreview = false
    private(set) var cleaningProgress: (done: Int, total: Int, title: String)?
    var lastResult: ExecutionSummary?

    private(set) var history: [AuditEntry] = []
    private(set) var disk = DiskInfo.current()
    private(set) var trashSize: Int64?
    private(set) var hasFullDiskAccess = AppState.checkFullDiskAccess()

    /// Set only by the screenshot tool: scan this folder as home, with default settings.
    var demoHome: URL?

    private var scanTask: Task<Void, Never>?
    private var context: ScanContext?
    private let log = AuditLog()

    init() {
        settings = SettingsStore.load()
        refreshHistory()
        refreshDisk()
    }

    // MARK: Derived

    func items(in c: ItemCategory) -> [CleanupItem] { items[c] ?? [] }
    var allItems: [CleanupItem] { items.values.flatMap { $0 } }
    var selectedItems: [CleanupItem] { allItems.filter { selection.contains($0.id) } }
    var selectedBytes: Int64 { selectedItems.map(\.size).reduce(0, +) }
    var hasScanned: Bool { lastScan != nil || phase == .scanning }

    func bytes(_ c: ItemCategory? = nil, _ v: Verdict) -> Int64 {
        (c.map { items(in: $0) } ?? allItems).filter { $0.verdict == v }.map(\.size).reduce(0, +)
    }

    func count(_ c: ItemCategory, _ v: Verdict) -> Int { items(in: c).filter { $0.verdict == v }.count }

    // MARK: Scanning

    func scan() {
        guard phase != .scanning else { return }
        scanTask?.cancel()
        items = [:]
        notes = [:]
        progress = [:]
        selection = []
        lastResult = nil
        phase = .scanning
        hasFullDiskAccess = Self.checkFullDiskAccess()
        let started = Date()
        let settings = demoHome == nil ? self.settings : CleanerSettings()
        let home = demoHome ?? FileManager.default.homeDirectoryForCurrentUser
        scanTask = Task {
            let ctx = await Task.detached { ScanContext(home: home, settings: settings) }.value
            self.context = ctx
            let stream = ScanEngine(context: ctx).run(categories: settings.enabledCategories)
            for await event in stream {
                self.apply(event)
            }
            self.running = []
            self.phase = .idle
            self.lastScan = Date()
            self.refreshDisk()
            if Date().timeIntervalSince(started) > 20 { Notifier.scanFinished(safeBytes: self.bytes(nil, .safe)) }
        }
    }

    func cancelScan() {
        scanTask?.cancel()
        running = []
        phase = .idle
    }

    private func apply(_ e: ScanEvent) {
        switch e {
        case .started(let c):
            running.insert(c)
        case .finished(let c):
            running.remove(c)
            progress[c] = nil
            items[c]?.sort { $0.size > $1.size }
        case .progress(let c, let msg):
            progress[c] = msg
        case .note(let c, let n):
            notes[c, default: []].append(n)
        case .item(let item):
            items[item.category, default: []].append(item)
            if item.verdict == .safe { selection.insert(item.id) }
        }
    }

    // MARK: Selection

    /// Returns false when the item needs confirmation first (the sheet is shown instead).
    func toggle(_ item: CleanupItem) {
        if selection.contains(item.id) {
            selection.remove(item.id)
            return
        }
        switch item.verdict {
        case .safe: selection.insert(item.id)
        case .review: pendingReview = item
        case .protected: break
        }
    }

    func confirmReview() {
        if let i = pendingReview { selection.insert(i.id) }
        pendingReview = nil
    }

    func selectAllSafe(in c: ItemCategory) {
        for i in items(in: c) where i.verdict == .safe { selection.insert(i.id) }
    }

    func deselectAll(in c: ItemCategory) {
        for i in items(in: c) { selection.remove(i.id) }
    }

    /// Adds a path to the exclusion list and drops its item.
    func exclude(_ item: CleanupItem) {
        for t in item.targets where !settings.exclusions.contains(t.path) {
            settings.exclusions.append(Paths.abbreviate(t.path))
        }
        selection.remove(item.id)
        items[item.category]?.removeAll { $0.id == item.id }
    }

    // MARK: Cleaning

    func clean() {
        let chosen = selectedItems.filter { $0.verdict != .protected }
        guard !chosen.isEmpty, phase == .idle else { return }
        phase = .cleaning
        showCleanPreview = false
        let settings = self.settings
        let existing = context
        Task {
            let ctx: ScanContext
            if let existing { ctx = existing } else { ctx = await Task.detached { ScanContext(settings: settings) }.value }
            let executor = CleanupExecutor(context: ctx, deleteRegenerableDirectly: settings.deleteRegenerableDirectly)
            let summary = await executor.execute(chosen) { done, total, item in
                Task { @MainActor in self.cleaningProgress = (done, total, item.title) }
            }
            let succeeded = Set(summary.outcomes.filter(\.succeeded).map(\.item.id))
            for c in ItemCategory.allCases { items[c]?.removeAll { succeeded.contains($0.id) } }
            selection.subtract(succeeded)
            cleaningProgress = nil
            lastResult = summary
            phase = .idle
            refreshHistory()
            refreshDisk()
        }
    }

    // MARK: History, disk, trash

    func refreshHistory() { history = log.entries(limit: 1000) }

    func refreshDisk() {
        disk = DiskInfo.current()
        Task.detached(priority: .utility) {
            let size = TrashBin.size()?.bytes
            await MainActor.run { self.trashSize = size }
        }
    }

    func restore(_ entry: AuditEntry) -> String? {
        do {
            try CleanupExecutor.restore(entry, log: log)
            refreshHistory()
            refreshDisk()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func emptyTrash() {
        Task.detached(priority: .userInitiated) {
            _ = try? TrashBin.empty()
            await MainActor.run {
                self.refreshHistory()
                self.refreshDisk()
            }
        }
    }

    func isRestorable(_ e: AuditEntry) -> Bool {
        guard e.kind == .trashed, let t = e.trashPath, let o = e.originalPath else { return false }
        return FileManager.default.fileExists(atPath: t) && !FileManager.default.fileExists(atPath: o)
    }

    // MARK: Permissions

    /// The TCC database is only readable with Full Disk Access.
    static func checkFullDiskAccess() -> Bool {
        let probe = NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db"
        let fd = open(probe, O_RDONLY)
        if fd >= 0 { close(fd); return true }
        return errno == ENOENT
    }

    func openFullDiskAccessSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }

    var appFootprint: (app: Int64, data: Int64) {
        let app = DirectorySizer.measure(Bundle.main.bundleURL).bytes
        let data = DirectorySizer.measure(AppPaths.supportDirectory).bytes
        return (app, data)
    }
}

enum Notifier {
    static var available: Bool { Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app" }

    static func requestPermission() {
        guard available else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
    }

    /// Only when the app is in the background: the window already shows results otherwise.
    @MainActor static func scanFinished(safeBytes: Int64) {
        guard available, !NSApp.isActive else { return }
        let content = UNMutableNotificationContent()
        content.title = "Scan finished"
        content.body = "\(Format.bytes(safeBytes)) can be cleaned safely. Items that need your review are not selected."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "scan", content: content, trigger: nil))
    }
}
