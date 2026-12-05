import Foundation

public enum Paths {
    /// Expands a leading `~` relative to `home`.
    public static func expand(_ path: String, home: URL) -> URL {
        if path == "~" { return home }
        if path.hasPrefix("~/") {
            return home.appendingPathComponent(String(path.dropFirst(2)))
        }
        return URL(fileURLWithPath: path)
    }

    /// Canonical path via realpath(3), which (unlike `URL.resolvingSymlinksInPath`) keeps the
    /// `/private` prefix of `/var` and `/tmp`, so comparisons between paths stay consistent.
    /// Falls back to the standardized path when the file doesn't exist.
    public static func real(_ path: String) -> String {
        guard let r = realpath(path, nil) else {
            return (path as NSString).standardizingPath
        }
        defer { free(r) }
        return String(cString: r)
    }

    /// Canonicalises the *parent* but keeps the last component as-is. This is what we want for
    /// deletion candidates: if the candidate itself is a symlink, the link is removed, not its target.
    public static func realParent(_ path: String) -> String {
        let ns = path as NSString
        let parent = real(ns.deletingLastPathComponent)
        return (parent as NSString).appendingPathComponent(ns.lastPathComponent)
    }

    /// `true` when `path` equals `ancestor` or lies inside it.
    public static func isInside(_ path: String, _ ancestor: String) -> Bool {
        if path == ancestor { return true }
        let a = ancestor.hasSuffix("/") ? ancestor : ancestor + "/"
        return path.hasPrefix(a)
    }

    /// The folder shown as `~`. Only changed by the screenshot tool, which scans a demo home.
    public nonisolated(unsafe) static var displayHome = NSHomeDirectory()

    /// Replaces the home folder prefix with `~` for display.
    public static func abbreviate(_ path: String, home: String = Paths.displayHome) -> String {
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }
}

public enum Format {
    public static func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }

    public static func age(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "—" }
        if abs(now.timeIntervalSince(date)) < 60 { return "just now" }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        return f.localizedString(for: date, relativeTo: now)
    }

    public static func days(_ interval: TimeInterval) -> Int { Int(interval / 86_400) }

    /// "3 days", "5 months"
    public static func duration(since date: Date, now: Date = Date()) -> String {
        if now.timeIntervalSince(date) < 60 { return "less than a minute" }
        let f = DateComponentsFormatter()
        f.unitsStyle = .full
        f.maximumUnitCount = 1
        f.allowedUnits = [.year, .month, .weekOfMonth, .day, .hour, .minute]
        return f.string(from: date, to: now) ?? "a while"
    }
}
