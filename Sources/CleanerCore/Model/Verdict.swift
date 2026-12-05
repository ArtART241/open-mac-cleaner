import Foundation

/// How confident the app is that an item can be removed.
///
/// The ordering matters: `safe < review < protected`. The safety pipeline only ever
/// *raises* a verdict (via `max`), so a later check can make an item stricter but
/// never more permissive.
public enum Verdict: Int, Codable, Sendable, Comparable, CaseIterable {
    /// An explicit rule says it is regenerable junk and no safety check objected. Pre-selected.
    case safe = 0
    /// Probably junk, but something is uncertain. Never pre-selected; needs explicit confirmation.
    case review = 1
    /// Must not be removed. Shown for transparency, never selectable.
    case protected = 2

    public static func < (a: Verdict, b: Verdict) -> Bool { a.rawValue < b.rawValue }

    public var label: String {
        switch self {
        case .safe: "Safe"
        case .review: "Needs review"
        case .protected: "Protected"
        }
    }
}

/// One human-readable explanation attached to an item.
public struct Reason: Codable, Sendable, Hashable {
    public enum Tone: String, Codable, Sendable {
        /// Neutral context ("Last used 4 months ago").
        case info
        /// Argues for removal ("Ignored by git").
        case ok
        /// Argues for caution ("You worked on this project 2 days ago").
        case caution
        /// Hard stop ("Contains files tracked by git").
        case block
    }

    public var tone: Tone
    public var text: String

    public init(_ tone: Tone, _ text: String) {
        self.tone = tone
        self.text = text
    }

    public static func info(_ t: String) -> Reason { Reason(.info, t) }
    public static func ok(_ t: String) -> Reason { Reason(.ok, t) }
    public static func caution(_ t: String) -> Reason { Reason(.caution, t) }
    public static func block(_ t: String) -> Reason { Reason(.block, t) }
}
