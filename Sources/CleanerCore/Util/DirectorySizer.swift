import Foundation

public struct SizeInfo: Sendable, Equatable {
    /// Allocated bytes on disk (what you actually get back), not logical file length.
    public var bytes: Int64
    public var fileCount: Int
    /// Newest modification time of anything inside.
    public var newestModification: Date?
    /// True when some entries couldn't be read (usually missing Full Disk Access).
    public var hadPermissionErrors: Bool

    public static let zero = SizeInfo(bytes: 0, fileCount: 0, newestModification: nil, hadPermissionErrors: false)
}

/// Measures folders with fts(3). This is several times faster than `FileManager.enumerator`
/// on huge trees like node_modules, and it never holds the tree in memory.
public enum DirectorySizer {
    public static func measure(_ url: URL, isCancelled: () -> Bool = { Task.isCancelled }) -> SizeInfo {
        var info = SizeInfo.zero
        let cPath = strdup(url.path)
        defer { free(cPath) }
        var argv: [UnsafeMutablePointer<CChar>?] = [cPath, nil]
        // FTS_PHYSICAL: never follow symlinks. FTS_XDEV: never cross into other volumes.
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return info }
        defer { fts_close(fts) }

        var newest: Int = 0
        var counter = 0
        while let ent = fts_read(fts) {
            counter += 1
            if counter & 0x3FF == 0, isCancelled() { break }
            let kind = Int32(ent.pointee.fts_info)
            switch kind {
            case FTS_F, FTS_SL, FTS_SLNONE, FTS_DEFAULT, FTS_D:
                guard let st = ent.pointee.fts_statp else { continue }
                info.bytes += Int64(st.pointee.st_blocks) * 512
                if kind != FTS_D { info.fileCount += 1 }
                let m = st.pointee.st_mtimespec.tv_sec
                if m > newest { newest = m }
            case FTS_DNR, FTS_ERR, FTS_NS:
                info.hadPermissionErrors = true
            default:
                break
            }
        }
        if newest > 0 { info.newestModification = Date(timeIntervalSince1970: TimeInterval(newest)) }
        return info
    }

    /// Modification date of the item itself (not its contents), without following symlinks.
    public static func ownModification(_ path: String) -> Date? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        // Full nanosecond precision: an `npm install` right after the scan must still be noticed.
        return Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec) + TimeInterval(st.st_mtimespec.tv_nsec) / 1e9)
    }

    public static func exists(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0
    }

    public static func isDirectory(_ path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFDIR
    }

    public static func isSymlink(_ path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFLNK
    }

    /// Device id, used to stay on the boot volume.
    public static func device(_ path: String) -> dev_t? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        return st.st_dev
    }
}
