import Foundation

public enum ScanEvent: Sendable {
    case started(ItemCategory)
    case item(CleanupItem)
    case note(ItemCategory, CategoryNote)
    case progress(ItemCategory, String)
    case finished(ItemCategory)
}

public typealias Emit = @Sendable (ScanEvent) -> Void

public protocol Scanner: Sendable {
    var category: ItemCategory { get }
    func scan(_ ctx: ScanContext, emit: @escaping Emit) async
}

extension Scanner {
    /// Judges a candidate and emits it.
    func submit(_ c: Candidate, _ ctx: ScanContext, _ emit: Emit) async {
        emit(.item(await SafetyPolicy.evaluate(c, in: ctx)))
    }
}

/// Runs all enabled scanners concurrently and streams the results.
public struct ScanEngine: Sendable {
    public let context: ScanContext

    public init(context: ScanContext) { self.context = context }

    public static func scanners(for categories: [ItemCategory]) -> [any Scanner] {
        categories.map { cat -> any Scanner in
            switch cat {
            case .devArtifacts: DevArtifactScanner()
            case .toolCaches: ToolCacheScanner()
            case .docker: DockerScanner()
            case .systemJunk: SystemJunkScanner()
            case .appLeftovers: AppLeftoverScanner()
            case .largeFiles: LargeFileScanner()
            }
        }
    }

    public func run(categories: [ItemCategory]? = nil) -> AsyncStream<ScanEvent> {
        let cats = categories ?? context.settings.enabledCategories
        let ctx = context
        return AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                await withTaskGroup(of: Void.self) { group in
                    for scanner in Self.scanners(for: cats) {
                        group.addTask {
                            continuation.yield(.started(scanner.category))
                            await scanner.scan(ctx) { continuation.yield($0) }
                            continuation.yield(.finished(scanner.category))
                        }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Convenience for the CLI and tests: collect everything.
    public func collect(categories: [ItemCategory]? = nil) async -> (items: [CleanupItem], notes: [ItemCategory: [CategoryNote]]) {
        var items: [CleanupItem] = []
        var notes: [ItemCategory: [CategoryNote]] = [:]
        for await e in run(categories: categories) {
            switch e {
            case .item(let i): items.append(i)
            case .note(let c, let n): notes[c, default: []].append(n)
            default: break
            }
        }
        return (items, notes)
    }
}

/// Small helper for building file-backed candidates.
enum Measure {
    static func target(_ path: String) -> (Target, SizeInfo) {
        let info = DirectorySizer.measure(URL(fileURLWithPath: path))
        return (Target(path: path, size: info.bytes, modified: DirectorySizer.ownModification(path)), info)
    }
}
