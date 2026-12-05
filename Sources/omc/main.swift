import CleanerCore
import Foundation

// omc — command-line companion of Open Mac Cleaner.
//
//   omc scan [--json] [--category dev,caches,docker,junk,leftovers,large] [--root PATH]...
//   omc clean [--yes] [--category …] [--root PATH]...   (only Safe items; dry run unless --yes)
//   omc history
//   omc restore <entry-id-prefix>

let usage = """
usage: omc scan  [--json] [--category LIST] [--root PATH]...
       omc clean [--yes] [--category LIST] [--root PATH]...   moves Safe items to the Trash (dry run without --yes)
       omc history
       omc restore ID

categories: dev, caches, docker, junk, leftovers, large
"""

let aliases: [String: ItemCategory] = [
    "dev": .devArtifacts, "caches": .toolCaches, "docker": .docker,
    "junk": .systemJunk, "leftovers": .appLeftovers, "large": .largeFiles,
]

var args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else { print(usage); exit(1) }
args.removeFirst()

var json = false, yes = false
var categories: [ItemCategory]?
var roots: [String] = []
var positional: [String] = []
var i = 0
while i < args.count {
    switch args[i] {
    case "--json": json = true
    case "--yes", "-y": yes = true
    case "--category", "-c":
        i += 1
        guard i < args.count else { print(usage); exit(1) }
        categories = args[i].split(separator: ",").compactMap { aliases[String($0)] ?? ItemCategory(rawValue: String($0)) }
    case "--root", "-r":
        i += 1
        guard i < args.count else { print(usage); exit(1) }
        roots.append((args[i] as NSString).expandingTildeInPath)
    case "-h", "--help": print(usage); exit(0)
    default: positional.append(args[i])
    }
    i += 1
}

var settings = SettingsStore.load()
if !roots.isEmpty { settings.projectRoots = roots }

func line(_ item: CleanupItem) -> String {
    let mark = switch item.verdict { case .safe: "✓ safe   "; case .review: "? review "; case .protected: "✗ protect" }
    let size = Format.bytes(item.size).padding(toLength: 10, withPad: " ", startingAt: 0)
    let top = item.reasons.first.map { "  — \($0.text)" } ?? ""
    return "\(mark) \(size) \(item.title)\(top)"
}

switch command {
case "scan", "clean":
    let ctx = ScanContext(settings: settings)
    let engine = ScanEngine(context: ctx)
    let cats = categories ?? settings.enabledCategories
    if !json { FileHandle.standardError.write("Scanning \(cats.map(\.shortTitle).joined(separator: ", "))…\n".data(using: .utf8)!) }
    let (items, notes) = await engine.collect(categories: cats)
    let sorted = items.sorted { ($0.category.rawValue, -$0.size) < ($1.category.rawValue, -$1.size) }

    if command == "scan" {
        if json {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            enc.dateEncodingStrategy = .iso8601
            print(String(decoding: try enc.encode(sorted), as: UTF8.self))
        } else {
            for cat in cats {
                let its = sorted.filter { $0.category == cat }
                let safe = its.filter { $0.verdict == .safe }.map(\.size).reduce(0, +)
                let review = its.filter { $0.verdict == .review }.map(\.size).reduce(0, +)
                print("\n■ \(cat.title): \(Format.bytes(safe)) safe, \(Format.bytes(review)) to review")
                for n in notes[cat] ?? [] { print("  ! \(n.text)") }
                for item in its { print("  " + line(item)) }
            }
        }
    } else {
        let safe = sorted.filter { $0.verdict == .safe }
        let total = safe.map(\.size).reduce(0, +)
        for item in safe { print(line(item)) }
        print("\n\(safe.count) safe items, \(Format.bytes(total)).")
        guard yes else {
            print("Dry run: nothing was changed. Re-run with --yes to move them to the Trash. Review items can only be cleaned in the app.")
            exit(0)
        }
        let summary = await CleanupExecutor(context: ctx).execute(safe)
        for o in summary.problems {
            print("skipped \(o.item.title): \(o.status)")
        }
        print("Moved \(Format.bytes(summary.trashedBytes)) to the Trash, freed \(Format.bytes(summary.freedBytes)).")
    }

case "history":
    for e in AuditLog().entries(limit: 200) {
        let id = e.id.uuidString.prefix(8)
        print("\(id)  \(e.date.formatted(date: .abbreviated, time: .shortened))  \(e.kind.rawValue.padding(toLength: 9, withPad: " ", startingAt: 0)) \(Format.bytes(e.size).padding(toLength: 10, withPad: " ", startingAt: 0)) \(e.originalPath.map { Paths.abbreviate($0) } ?? e.title)")
    }

case "restore":
    guard let prefix = positional.first?.uppercased(),
          let entry = AuditLog().entries().first(where: { $0.kind == .trashed && $0.id.uuidString.hasPrefix(prefix) }) else {
        print("No trashed entry with that id. See `omc history`.")
        exit(1)
    }
    do {
        try CleanupExecutor.restore(entry)
        print("Restored \(entry.originalPath ?? entry.title)")
    } catch {
        print("Couldn't restore: \(error.localizedDescription)")
        exit(1)
    }

default:
    print(usage)
    exit(1)
}
