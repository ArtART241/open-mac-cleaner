import Foundation

struct SystemJunkScanner: Scanner {
    let category = ItemCategory.systemJunk
    static let minimumCacheBytes: Int64 = 5 << 20
    /// Downloads are review-only, so small files would just be noise.
    static let minimumDownloadBytes: Int64 = 10 << 20

    func scan(_ ctx: ScanContext, emit: @escaping Emit) async {
        let home = ctx.homePath
        let apps = InstalledApps.discover(home: home)
        await scanAppCaches(ctx, apps, emit)
        if Task.isCancelled { return }
        await scanOldFiles(ctx, folder: home + "/Library/Logs", skip: ["DiagnosticReports"], id: "logs",
                           title: "Old log files", why: "Log files nothing has written to in a long time", emit)
        await scanOldFiles(ctx, folder: home + "/Library/Logs/DiagnosticReports", skip: [], id: "crash-reports",
                           title: "Old crash reports", why: "Crash and hang reports already shown to you or sent to developers", emit)
        if Task.isCancelled { return }
        await scanDownloads(ctx, apps, emit)
    }

    // MARK: ~/Library/Caches

    private func scanAppCaches(_ ctx: ScanContext, _ apps: InstalledApps, _ emit: Emit) async {
        let base = ctx.homePath + "/Library/Caches"
        guard let children = try? FileManager.default.contentsOfDirectory(atPath: base) else {
            emit(.note(category, CategoryNote(.warning, "Couldn't read ~/Library/Caches. Grant Full Disk Access to include app caches.")))
            return
        }
        emit(.progress(category, "Measuring app caches"))
        for name in children.sorted() where !name.hasPrefix(".") && !Rules.cacheChildrenOwnedByTools.contains(name) {
            if Task.isCancelled { return }
            let path = base + "/" + name
            guard DirectorySizer.isDirectory(path) else { continue }
            let (t, info) = Measure.target(path)
            guard info.bytes >= Self.minimumCacheBytes else { continue }

            var c = Candidate(id: "cache:" + path, title: name, subtitle: Paths.abbreviate(path), category: .systemJunk,
                              baseVerdict: .safe, reasons: [.ok("Apps keep re-creatable data in Caches; macOS may purge it on its own")],
                              rebuildHint: "recreated by the app when needed", regenerable: true, targets: [t],
                              size: info.bytes, lastModified: info.newestModification, ruleID: "app-cache")
            if name.hasPrefix("com.apple.") {
                c.baseVerdict = .review
                c.reasons.append(.caution("Belongs to a macOS component that may be using it right now"))
            } else if InstalledApps.looksLikeBundleID(name) {
                c.ownerBundleID = name
                if !apps.owns(identifier: name) { c.reasons.append(.ok("The app it belongs to isn't installed anymore")) }
            } else if apps.owns(name: name) {
                c.ownerAppNames = [name]
            } else {
                c.baseVerdict = .review
                c.reasons.append(.caution("Couldn't tell which app or tool this cache belongs to"))
            }
            if info.hadPermissionErrors {
                c.reasons.append(.caution("Some files couldn't be read (Full Disk Access may be missing)"))
            }
            await submit(c, ctx, emit)
        }
    }

    // MARK: Old logs / crash reports

    private func scanOldFiles(_ ctx: ScanContext, folder: String, skip: Set<String>, id: String, title: String,
                              why: String, _ emit: Emit) async {
        guard let children = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return }
        let cutoff = ctx.now.addingTimeInterval(-TimeInterval(ctx.settings.logMinAgeDays) * 86_400)
        var targets: [Target] = []
        var total: Int64 = 0
        var newest: Date?
        for name in children where !skip.contains(name) && !name.hasPrefix(".") {
            let path = folder + "/" + name
            if DirectorySizer.isSymlink(path) { continue }
            let (t, info) = Measure.target(path)
            // Use the newest file inside, so a folder that is still being written to is skipped.
            guard let m = info.newestModification ?? t.modified, m < cutoff else { continue }
            targets.append(t)
            total += info.bytes
            newest = max(newest ?? .distantPast, m)
        }
        guard !targets.isEmpty, total >= 1 << 20 else { return }
        let c = Candidate(id: "junk:" + id, title: "\(title) (\(targets.count))",
                          subtitle: "\(Paths.abbreviate(folder)) · older than \(ctx.settings.logMinAgeDays) days",
                          category: .systemJunk, baseVerdict: .safe,
                          reasons: [.ok(why), .info("Nothing written in the last \(ctx.settings.logMinAgeDays) days")],
                          regenerable: false, targets: targets, size: total, lastModified: newest, ruleID: id)
        await submit(c, ctx, emit)
    }

    // MARK: Downloads

    private func scanDownloads(_ ctx: ScanContext, _ apps: InstalledApps, _ emit: Emit) async {
        let folder = ctx.homePath + "/Downloads"
        guard let children = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return }
        emit(.progress(category, "Checking Downloads"))
        let cutoff = ctx.now.addingTimeInterval(-TimeInterval(ctx.settings.downloadsMinAgeDays) * 86_400)
        let siblings = Set(children)
        for name in children where !name.hasPrefix(".") {
            if Task.isCancelled { return }
            let path = folder + "/" + name
            if DirectorySizer.isSymlink(path) { continue }
            let (t, info) = Measure.target(path)
            guard info.bytes >= Self.minimumDownloadBytes else { continue }
            let used = FileUsage.lastUsed(path, modified: info.newestModification ?? t.modified)
            guard used < cutoff else { continue }
            var c = Candidate(id: "dl:" + path, title: name, subtitle: Paths.abbreviate(path), category: .systemJunk,
                              baseVerdict: .review, reasons: [.info("Downloaded or last opened \(Format.duration(since: used, now: ctx.now)) ago")],
                              regenerable: false, targets: [t], size: info.bytes, lastModified: used, ruleID: "old-download")
            if let kind = FileKind.describe(name) { c.reasons.insert(.info(kind), at: 0) }
            for hint in DownloadHints.hints(for: name, in: folder, siblings: siblings, size: info.bytes, apps: apps) {
                c.reasons.insert(.ok(hint), at: 0)
            }
            c.reasons.append(.caution("Downloads can contain things you meant to keep; check before removing"))
            await submit(c, ctx, emit)
        }
    }
}

enum FileUsage {
    /// Best guess at when you last used a file: Spotlight's "last opened", the date it was added
    /// to its folder, and its modification date. Access time isn't reliable on APFS.
    static func lastUsed(_ path: String, modified: Date?) -> Date {
        var dates: [Date] = [modified ?? .distantPast]
        if let item = MDItemCreate(kCFAllocatorDefault, path as CFString) {
            for attr in [kMDItemLastUsedDate, kMDItemDateAdded] {
                if let d = MDItemCopyAttribute(item, attr) as? Date { dates.append(d) }
            }
        }
        return dates.max()!
    }
}

enum FileKind {
    static func describe(_ name: String) -> String? {
        switch (name as NSString).pathExtension.lowercased() {
        case "dmg", "pkg", "mpkg", "xip": return "Installer; usually not needed after installing"
        case "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar": return "Archive; check whether you already extracted it"
        case "iso", "img": return "Disk image"
        case "vmdk", "qcow2", "vdi", "vhd", "vhdx", "utm", "pvm": return "Virtual machine disk; may contain a whole OS installation"
        case "mov", "mp4", "mkv", "avi", "m4v", "webm": return "Video"
        case "ipa", "apk", "aab": return "App build"
        case "sql", "dump", "bak", "sqlite", "db": return "Database file or dump"
        case "log": return "Log file"
        case "ova", "ovf", "box": return "Virtual machine image"
        default: return nil
        }
    }
}

/// Cheap observations that make a download more obviously redundant. They add context only;
/// downloads always stay "review".
enum DownloadHints {
    static func hints(for name: String, in folder: String, siblings: Set<String>, size: Int64, apps: InstalledApps) -> [String] {
        var out: [String] = []
        let ns = name as NSString
        let ext = ns.pathExtension.lowercased()
        let base = ns.deletingPathExtension

        // "Report.zip" next to a "Report" folder → already extracted.
        if ["zip", "tar", "tgz", "gz", "7z", "rar", "xz"].contains(ext) {
            let stem = base.hasSuffix(".tar") ? (base as NSString).deletingPathExtension : base
            if siblings.contains(stem), DirectorySizer.isDirectory(folder + "/" + stem) {
                out.append("Already extracted next to it (“\(stem)”)")
            }
        }

        // "Slides (1).pptx" when "Slides.pptx" exists with the same size → duplicate download.
        if let r = base.range(of: #" ?\(\d+\)$"#, options: .regularExpression) {
            let original = String(base[..<r.lowerBound]) + (ext.isEmpty ? "" : "." + ns.pathExtension)
            if siblings.contains(original) {
                let other = DirectorySizer.measure(URL(fileURLWithPath: folder + "/" + original)).bytes
                if other == size { out.append("Duplicate of “\(original)” (same size)") }
            }
        }

        // "Firefox.dmg" when Firefox is installed → installer no longer needed.
        if ["dmg", "pkg", "mpkg"].contains(ext) {
            let appName = base.split(whereSeparator: { "-_ .".contains($0) }).first.map(String.init) ?? base
            if appName.count >= 3, apps.owns(name: appName) {
                out.append("\(appName) is installed, so this installer is probably no longer needed")
            }
        }
        return out
    }
}
