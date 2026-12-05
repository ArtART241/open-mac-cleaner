import Foundation

/// Finds data of apps that are no longer installed. Everything here is "review": an app may
/// live outside /Applications, or a command-line tool may use a folder named like an app.
struct AppLeftoverScanner: Scanner {
    let category = ItemCategory.appLeftovers
    static let minimumBytes: Int64 = 512 << 10

    /// Library subfolders where apps keep per-app data, and how entries are named there.
    static let locations: [(String, String)] = [
        ("Library/Application Support", "Application Support"),
        ("Library/Containers", "Containers"),
        ("Library/Group Containers", "Group Containers"),
        ("Library/Preferences", "Preferences"),
        ("Library/Saved Application State", "Saved State"),
        ("Library/HTTPStorages", "HTTP Storage"),
        ("Library/WebKit", "WebKit"),
    ]

    /// Folders in Application Support that belong to macOS or are shared, not to one app.
    static let systemNames: Set<String> = [
        "addressbook", "crashreporter", "knowledge", "clouddocs", "callhistorydb", "callhistorytransactions", "mobilesync",
        "dock", "icloud", "fileprovider", "applemediaservices", "syncservices", "animoji", "diskimages", "caches",
        "ubiquity", "familycircle", "facetime", "app store", "quick look", "spotlight", "openmaccleaner", "accessibility",
        "chromium", "google", "microsoft", "mozilla", "jetbrains", "code", "cursor", "steam", "discord",
    ]

    struct Group {
        var key: String
        var display: String
        var paths: [(String, String)] = []   // (path, location label)
    }

    func scan(_ ctx: ScanContext, emit: @escaping Emit) async {
        let home = ctx.homePath
        emit(.progress(category, "Looking up installed apps"))
        let apps = InstalledApps.discover(home: home)
        var groups: [String: Group] = [:]
        var unreadable: [String] = []

        for (rel, label) in Self.locations {
            let dir = home + "/" + rel
            guard let entries = try? FileManager.default.contentsOfDirectory(atPath: dir) else {
                unreadable.append(label)
                continue
            }
            for raw in entries where !raw.hasPrefix(".") {
                guard let key = Self.identifier(for: raw, location: label) else { continue }
                if Self.isOwned(key, apps: apps, processes: ctx.processes) { continue }
                groups[key.lowercased(), default: Group(key: key, display: key)].paths.append((dir + "/" + raw, label))
            }
        }
        if !unreadable.isEmpty {
            emit(.note(category, CategoryNote(.warning, "Couldn't read \(unreadable.joined(separator: ", ")). Grant Full Disk Access for a complete scan.")))
        }

        for g in groups.values.sorted(by: { $0.key < $1.key }) {
            if Task.isCancelled { return }
            emit(.progress(category, "Measuring \(g.display)"))
            var targets: [Target] = []
            var total = SizeInfo.zero
            for (p, _) in g.paths {
                let (t, info) = Measure.target(p)
                targets.append(t)
                total.bytes += info.bytes
                total.hadPermissionErrors = total.hadPermissionErrors || info.hadPermissionErrors
                total.newestModification = max(total.newestModification ?? .distantPast, info.newestModification ?? .distantPast)
            }
            guard total.bytes >= Self.minimumBytes else { continue }
            let labels = Array(Set(g.paths.map(\.1))).sorted().joined(separator: ", ")
            var c = Candidate(id: "leftover:" + g.key.lowercased(), title: g.display,
                              subtitle: "\(g.paths.count) location\(g.paths.count == 1 ? "" : "s") · \(labels)",
                              category: .appLeftovers, baseVerdict: .review,
                              reasons: [.caution("No installed app matches “\(g.key)”. It may still belong to a command-line tool or an app installed somewhere unusual")],
                              regenerable: false, targets: targets, size: total.bytes,
                              lastModified: total.newestModification, ruleID: "leftover")
            if let m = total.newestModification, m > .distantPast {
                let ago = Format.duration(since: m, now: ctx.now)
                if ctx.now.timeIntervalSince(m) < 30 * 86_400 {
                    c.reasons.append(.caution("Something wrote to it \(ago) ago, so it may still be in use"))
                } else {
                    c.reasons.append(.ok("Untouched for \(ago)"))
                }
            }
            if total.hadPermissionErrors {
                c.reasons.append(.caution("Parts couldn't be read; the size may be underestimated"))
            }
            await submit(c, ctx, emit)
        }

        await scanLaunchAgents(ctx, emit)
    }

    /// Normalises an entry name to the identifier of the app it belongs to.
    static func identifier(for raw: String, location: String) -> String? {
        var name = raw
        for ext in [".plist", ".savedState", ".binarycookies"] where name.hasSuffix(ext) {
            name = String(name.dropLast(ext.count))
        }
        if location == "Group Containers" {
            // "UBF8T346G9.com.microsoft.teams" / "group.com.vendor.app" → "com.microsoft.teams"
            if name.hasPrefix("group.") { name = String(name.dropFirst(6)) }
            else if let dot = name.firstIndex(of: "."), name.distance(from: name.startIndex, to: dot) == 10 {
                name = String(name[name.index(after: dot)...])
            }
        }
        let lower = name.lowercased()
        if lower.hasPrefix("com.apple.") || lower.hasPrefix("apple") || lower == "byhost" { return nil }
        if location == "Preferences" || location == "Saved State" || location == "Containers"
            || location == "HTTP Storage" || location == "WebKit" || location == "Group Containers" {
            return InstalledApps.looksLikeBundleID(name) ? name : nil
        }
        // Application Support: bundle ids, or app/vendor names. All-lowercase dot-less names are
        // usually system daemons or CLI tools, which we don't judge.
        if systemNames.contains(lower) { return nil }
        if InstalledApps.looksLikeBundleID(name) { return name }
        if name == lower { return nil }
        return name
    }

    static func isOwned(_ key: String, apps: InstalledApps, processes: ProcessSnapshot) -> Bool {
        if InstalledApps.looksLikeBundleID(key) {
            if apps.owns(identifier: key) { return true }
            if processes.isAppRunning(bundleID: key) { return true }
            // Shared group containers: owned if the vendor still has an app installed.
            let parts = key.lowercased().split(separator: ".")
            if parts.count >= 2, apps.vendors.contains(String(parts[1])), key.contains("shared") || key.contains("group") {
                return true
            }
            return false
        }
        return apps.owns(name: key) || processes.runningAppNames.contains(key.lowercased())
            || processes.isRunning(processNamed: [key]) != nil
    }

    // MARK: Launch agents pointing at programs that no longer exist

    private func scanLaunchAgents(_ ctx: ScanContext, _ emit: Emit) async {
        let dir = ctx.homePath + "/Library/LaunchAgents"
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return }
        for name in entries where name.hasSuffix(".plist") {
            let path = dir + "/" + name
            guard let plist = NSDictionary(contentsOfFile: path) else { continue }
            let program = (plist["Program"] as? String) ?? (plist["ProgramArguments"] as? [String])?.first
            guard let program, program.hasPrefix("/"), !FileManager.default.fileExists(atPath: program) else { continue }
            let (t, info) = Measure.target(path)
            let c = Candidate(id: "agent:" + path, title: "Login item \(name.replacingOccurrences(of: ".plist", with: ""))",
                              subtitle: Paths.abbreviate(path), category: .appLeftovers, baseVerdict: .review,
                              reasons: [.ok("Starts at login, but its program no longer exists: \(Paths.abbreviate(program))"),
                                        .info("Removing it stops macOS from trying to launch it; log out and back in to unload it")],
                              regenerable: false, targets: [t], size: info.bytes, lastModified: t.modified, ruleID: "dead-launch-agent")
            await submit(c, ctx, emit)
        }
    }
}
