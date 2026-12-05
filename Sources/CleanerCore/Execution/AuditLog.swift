import Foundation

public struct AuditEntry: Codable, Sendable, Identifiable, Hashable {
    public enum Kind: String, Codable, Sendable { case trashed, deleted, command, restored, skipped, failed }

    public var id: UUID
    public var date: Date
    public var kind: Kind
    public var title: String
    public var category: ItemCategory?
    public var originalPath: String?
    public var trashPath: String?
    public var size: Int64
    public var verdict: Verdict?
    public var detail: String?

    public init(kind: Kind, title: String, category: ItemCategory?, originalPath: String? = nil, trashPath: String? = nil,
                size: Int64 = 0, verdict: Verdict? = nil, detail: String? = nil, date: Date = Date()) {
        self.id = UUID()
        self.date = date
        self.kind = kind
        self.title = title
        self.category = category
        self.originalPath = originalPath
        self.trashPath = trashPath
        self.size = size
        self.verdict = verdict
        self.detail = detail
    }
}

/// Append-only JSON-lines log of everything the app did. Rotated at 5 MB so the
/// app's own footprint stays small.
public final class AuditLog: @unchecked Sendable {
    public static let maxBytes = 5 << 20
    public let url: URL
    private let lock = NSLock()

    public init(url: URL = AppPaths.auditLog) { self.url = url }

    public func append(_ entry: AuditEntry) {
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        rotateIfNeeded()
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard var data = try? enc.encode(entry) else { return }
        data.append(0x0A)
        if let h = try? FileHandle(forWritingTo: url) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }

    /// Newest first.
    public func entries(limit: Int = 2000) -> [AuditEntry] {
        lock.lock(); defer { lock.unlock() }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        var out: [AuditEntry] = []
        // Oldest file first; within a file lines are chronological. Reversing gives newest first
        // without relying on timestamps (several entries can share the same second).
        for file in [rotatedURL, url] {
            guard let data = try? Data(contentsOf: file) else { continue }
            for line in data.split(separator: 0x0A) {
                if let e = try? dec.decode(AuditEntry.self, from: Data(line)) { out.append(e) }
            }
        }
        return Array(out.reversed().prefix(limit))
    }

    var rotatedURL: URL { url.deletingPathExtension().appendingPathExtension("1.jsonl") }

    private func rotateIfNeeded() {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? Int, size > Self.maxBytes else { return }
        try? FileManager.default.removeItem(at: rotatedURL)
        try? FileManager.default.moveItem(at: url, to: rotatedURL)
    }

    public var diskUsage: Int64 {
        [url, rotatedURL].reduce(0) { sum, u in
            sum + Int64((try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int) ?? 0)
        }
    }
}
