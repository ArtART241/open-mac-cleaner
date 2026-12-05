import Foundation

public enum GuardResult: Equatable, Sendable {
    case allowed
    case protected(String)
}

/// The hard denylist. Runs at scan time *and* again right before anything is removed,
/// so even a bug in a scanner or a stale UI selection can't reach these paths.
public struct PathGuard: Sendable {
    public let home: String
    public let allowedRoots: [String]
    public let exclusions: [String]
    private let homeDevice: dev_t?

    /// Folders directly in home that are never removed as a whole.
    static let topLevelHomeFolders: Set<String> = [
        "Library", "Documents", "Desktop", "Downloads", "Pictures", "Movies", "Music",
        "Applications", "Public", ".Trash", "Sites",
    ]

    /// Home-relative locations that are never touched, with the reason shown to the user.
    static let protectedHomePaths: [(String, String)] = [
        (".ssh", "SSH keys and config"),
        (".gnupg", "GPG keys"),
        (".aws", "AWS credentials"),
        (".azure", "Azure credentials"),
        (".kube", "Kubernetes credentials"),
        (".docker", "Docker credentials and contexts"),
        (".config", "Tool configuration (often contains tokens)"),
        (".password-store", "Password store"),
        (".local/share/keyrings", "Keyrings"),
        ("Library/Keychains", "Keychains"),
        ("Library/Mobile Documents", "iCloud Drive"),
        ("Library/CloudStorage", "Cloud storage (Dropbox, Google Drive, OneDrive…)"),
        ("Library/Mail", "Mail data"),
        ("Library/Messages", "Messages history"),
        ("Library/Accounts", "Internet accounts"),
        ("Library/Cookies", "Cookies"),
        ("Library/Calendars", "Calendars"),
        ("Library/Safari", "Safari data"),
        ("Library/Application Support/AddressBook", "Contacts"),
        ("Library/Application Support/OpenMacCleaner", "This app's own history"),
    ]

    static let systemPrefixes = ["/System", "/usr", "/bin", "/sbin", "/private/etc", "/private/var/db",
                                 "/Library", "/Applications", "/opt", "/cores", "/Volumes"]

    static let secretFileNames: Set<String> = [
        ".netrc", ".npmrc", ".pypirc", ".pgpass", ".git-credentials", "credentials", "id_rsa",
        "id_ed25519", "id_ecdsa", "id_dsa", ".htpasswd", "secrets.json", "secrets.yaml", "secrets.yml",
    ]
    static let secretExtensions: Set<String> = [
        "pem", "key", "p12", "pfx", "kdbx", "keychain", "keychain-db", "gpg", "asc", "jks", "keystore",
        "mobileprovision", "p8",
    ]
    static let libraryPackages: Set<String> = ["photoslibrary", "musiclibrary", "tvlibrary", "photolibrary", "aplibrary"]

    public init(home: URL, extraRoots: [URL] = [], exclusions: [String] = []) {
        self.home = Paths.real(home.path)
        self.allowedRoots = extraRoots.map { Paths.real($0.path) }
        self.exclusions = exclusions.map { Paths.real($0) }
        self.homeDevice = DirectorySizer.device(self.home)
    }

    public func check(_ rawPath: String) -> GuardResult {
        let path = Paths.realParent(rawPath)

        if path == "/" { return .protected("The root of your disk") }
        for p in Self.systemPrefixes where Paths.isInside(path, p) {
            // Only system locations *outside* the home folder are blocked here.
            if !Paths.isInside(path, home) { return .protected("System location (\(p))") }
        }

        let inHome = Paths.isInside(path, home)
        let inRoot = allowedRoots.contains { Paths.isInside(path, $0) }
        guard inHome || inRoot else { return .protected("Outside your home folder") }

        if path == home { return .protected("Your home folder") }
        if allowedRoots.contains(path) { return .protected("A configured project folder") }

        if inHome {
            let rel = String(path.dropFirst(home.count + 1))
            if Self.topLevelHomeFolders.contains(rel) { return .protected("A standard top-level folder (~/\(rel))") }
            for (prefix, why) in Self.protectedHomePaths where Paths.isInside(rel, prefix) {
                return .protected(why)
            }
            if rel.hasPrefix("Library/Containers/com.apple.") || rel.hasPrefix("Library/Group Containers/group.com.apple.")
                || (rel.hasPrefix("Library/Group Containers/") && rel.contains(".com.apple.")) {
                return .protected("Data of a built-in Apple app")
            }
        }

        let components = path.split(separator: "/")
        if components.contains(".git") { return .protected("Git repository data") }
        for c in components {
            let ext = (c as NSString).pathExtension.lowercased()
            if Self.libraryPackages.contains(ext) { return .protected("Photos/Music library") }
        }

        let name = (path as NSString).lastPathComponent
        let lower = name.lowercased()
        let ext = (lower as NSString).pathExtension
        if lower == ".env" || lower.hasPrefix(".env.") || Self.secretFileNames.contains(lower) || Self.secretExtensions.contains(ext) {
            return .protected("May contain secrets or keys")
        }

        for ex in exclusions where Paths.isInside(path, ex) {
            return .protected("You excluded this path")
        }

        if DirectorySizer.exists(path + "/.git") {
            return .protected("This is a git repository (contains source code and history)")
        }

        if let hd = homeDevice, let d = DirectorySizer.device(path), d != hd, !inRoot {
            return .protected("On another volume")
        }
        return .allowed
    }

    /// Personal content folders: items here can never be better than "review".
    public func isUserContent(_ rawPath: String) -> Bool {
        let path = Paths.realParent(rawPath)
        for f in ["Documents", "Desktop", "Pictures", "Movies", "Music", "Public"] {
            if Paths.isInside(path, home + "/" + f) { return true }
        }
        return false
    }
}
