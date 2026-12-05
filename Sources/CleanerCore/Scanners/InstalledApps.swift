import AppKit

/// What's installed, used to tell an app's data apart from data an uninstalled app left behind.
struct InstalledApps: Sendable {
    var bundleIDs: Set<String> = []
    /// Lowercased app names and CFBundleNames ("visual studio code", "code").
    var names: Set<String> = []
    /// Lowercased vendor components of bundle ids ("google" for com.google.Chrome).
    var vendors: Set<String> = []

    static let searchDirs = ["/Applications", "/Applications/Utilities", "/System/Applications",
                             "/System/Applications/Utilities", "/System/Library/CoreServices",
                             "/Applications/Setapp", "/Library/Application Support"]

    static func discover(home: String) -> InstalledApps {
        var apps = InstalledApps()
        let dirs = searchDirs + [home + "/Applications", home + "/Applications/Chrome Apps.localized"]
        for dir in dirs { apps.collect(dir, depth: 0) }
        // Homebrew casks and other apps outside the usual places are known to LaunchServices
        // and are checked lazily via NSWorkspace in `owns`.
        return apps
    }

    private mutating func collect(_ dir: String, depth: Int) {
        guard depth <= 2, let entries = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return }
        for name in entries {
            let path = dir + "/" + name
            if name.hasSuffix(".app") {
                add(appAt: path)
                // Some apps embed helper apps with their own ids (login items, helpers).
                collect(path + "/Contents/Library/LoginItems", depth: 2)
            } else if depth < 2, DirectorySizer.isDirectory(path), !name.hasPrefix(".") {
                collect(path, depth: depth + 1)
            }
        }
    }

    private mutating func add(appAt path: String) {
        names.insert(((path as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased())
        guard let plist = NSDictionary(contentsOfFile: path + "/Contents/Info.plist") else { return }
        if let id = plist["CFBundleIdentifier"] as? String {
            bundleIDs.insert(id.lowercased())
            let parts = id.lowercased().split(separator: ".")
            if parts.count >= 2 { vendors.insert(String(parts[1])) }
        }
        if let n = plist["CFBundleName"] as? String { names.insert(n.lowercased()) }
        if let n = plist["CFBundleExecutable"] as? String { names.insert(n.lowercased()) }
    }

    /// Does an installed app own this bundle-id-like identifier?
    func owns(identifier raw: String) -> Bool {
        let id = raw.lowercased()
        if bundleIDs.contains(id) { return true }
        // App extensions, helpers and plugins: com.vendor.app.something
        if bundleIDs.contains(where: { id.hasPrefix($0 + ".") }) { return true }
        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: raw) != nil { return true }
        return false
    }

    /// Looser check for folder names that aren't bundle ids ("Slack", "Google").
    func owns(name raw: String) -> Bool {
        let n = raw.lowercased()
        return names.contains(n) || vendors.contains(n) || names.contains { $0.hasPrefix(n + " ") }
    }

    static func looksLikeBundleID(_ s: String) -> Bool {
        let parts = s.split(separator: ".")
        return parts.count >= 3 && parts.allSatisfy { !$0.isEmpty && !$0.contains(" ") }
    }
}
