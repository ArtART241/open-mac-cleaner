import Foundation

/// Big files you haven't used in a long time. Never "safe": only you know if they matter.
struct LargeFileScanner: Scanner {
    let category = ItemCategory.largeFiles
    static let maxResults = 150

    func scan(_ ctx: ScanContext, emit: @escaping Emit) async {
        let home = ctx.homePath
        let minBytes = Int64(ctx.settings.largeFileMinMB) << 20
        let cutoff = ctx.now.addingTimeInterval(-TimeInterval(ctx.settings.largeFileMinAgeDays) * 86_400)
        emit(.progress(category, "Searching your home folder for large files"))

        let skipNames: Set<String> = Set(Rules.artifacts.flatMap(\.names)).union(Rules.doNotDescend).union(["Downloads"])
        var hits: [(path: String, size: Int64, mtime: Date)] = []

        let cPath = strdup(home)
        defer { free(cPath) }
        var argv: [UnsafeMutablePointer<CChar>?] = [cPath, nil]
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return }
        defer { fts_close(fts) }
        var counter = 0
        while let ent = fts_read(fts) {
            counter += 1
            if counter & 0xFFF == 0, Task.isCancelled { return }
            let info = Int32(ent.pointee.fts_info)
            if info == FTS_D {
                let name = (String(cString: ent.pointee.fts_path) as NSString).lastPathComponent
                let level = Int(ent.pointee.fts_level)
                // Skip Library and dot-folders at the top (caches are handled by other categories),
                // build output anywhere, and bundles/packages.
                if (level == 1 && name.hasPrefix(".")) || skipNames.contains(name)
                    || Rules.packageExtensions.contains((name as NSString).pathExtension) {
                    fts_set(fts, ent, FTS_SKIP)
                }
                continue
            }
            guard info == FTS_F, let st = ent.pointee.fts_statp else { continue }
            let size = Int64(st.pointee.st_blocks) * 512
            guard size >= minBytes else { continue }
            let path = String(cString: ent.pointee.fts_path)
            let mtime = Date(timeIntervalSince1970: TimeInterval(st.pointee.st_mtimespec.tv_sec))
            hits.append((path, size, mtime))
        }

        // Keep only the biggest few, then ask Spotlight when they were last opened.
        hits.sort { $0.size > $1.size }
        var emitted = 0
        for h in hits {
            if emitted >= Self.maxResults || Task.isCancelled { break }
            let used = FileUsage.lastUsed(h.path, modified: h.mtime)
            guard used < cutoff else { continue }
            emitted += 1
            let name = (h.path as NSString).lastPathComponent
            var c = Candidate(id: "large:" + h.path, title: name, subtitle: Paths.abbreviate(h.path), category: .largeFiles,
                              baseVerdict: .review, reasons: [.info("Not opened or changed for \(Format.duration(since: used, now: ctx.now))")],
                              regenerable: false, targets: [Target(path: h.path, size: h.size, modified: h.mtime)],
                              size: h.size, lastModified: used, ruleID: "large-file")
            if let kind = FileKind.describe(name) { c.reasons.insert(.info(kind), at: 0) }
            c.reasons.append(.caution("Only you can tell whether this file is still needed"))
            await submit(c, ctx, emit)
        }
    }
}
