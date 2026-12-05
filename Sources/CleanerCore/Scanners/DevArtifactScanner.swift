import Foundation

struct DevArtifactScanner: Scanner {
    let category = ItemCategory.devArtifacts
    /// Below this size an artifact isn't worth a row.
    static let minimumBytes: Int64 = 1 << 20

    struct Found: Sendable {
        var path: String
        var projectRoot: String
        var rule: ArtifactRule?   // nil = orphaned dependency folder
        var name: String
    }

    func scan(_ ctx: ScanContext, emit: @escaping Emit) async {
        let roots = ctx.projectRoots
        if roots.isEmpty {
            emit(.note(category, CategoryNote(.info, "None of the configured project folders exist. Add yours in Settings.")))
            return
        }
        var found: [Found] = []
        for root in roots {
            emit(.progress(category, "Looking through \(Paths.abbreviate(root.path))"))
            Self.walk(Paths.real(root.path), depth: 0, into: &found)
            if Task.isCancelled { return }
        }

        // Measure and judge in parallel, at most 4 at a time (disk-bound work).
        await withTaskGroup(of: Void.self) { group in
            var running = 0
            for f in found {
                if Task.isCancelled { break }
                if running >= 4 { await group.next(); running -= 1 }
                running += 1
                group.addTask {
                    emit(.progress(category, "Measuring \(Paths.abbreviate(f.path))"))
                    guard let c = Self.candidate(for: f) else { return }
                    await submit(c, ctx, emit)
                }
            }
        }
    }

    static func walk(_ dir: String, depth: Int, into found: inout [Found]) {
        guard depth <= 10, !Task.isCancelled,
              let entries = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return }
        let siblings = Set(entries)
        for name in entries {
            let path = dir + "/" + name
            guard DirectorySizer.isDirectory(path) else { continue } // lstat: symlinks are skipped
            if Rules.doNotDescend.contains(name) { continue }
            if Rules.packageExtensions.contains((name as NSString).pathExtension) { continue }

            if let rule = Rules.artifacts.first(where: { $0.matches(name: name, path: path, siblings: siblings) }) {
                found.append(Found(path: path, projectRoot: dir, rule: rule, name: name))
                continue // never descend into build output
            }
            if Rules.orphanNames.contains(name) {
                found.append(Found(path: path, projectRoot: dir, rule: nil, name: name))
                continue
            }
            walk(path, depth: depth + 1, into: &found)
        }
    }

    static func candidate(for f: Found) -> Candidate? {
        let (target, info) = Measure.target(f.path)
        guard info.bytes >= minimumBytes else { return nil }
        let project = (f.projectRoot as NSString).lastPathComponent
        var c = Candidate(id: "dev:" + f.path,
                          title: "\(project) › \(f.name)",
                          subtitle: Paths.abbreviate(f.path),
                          category: .devArtifacts,
                          baseVerdict: f.rule?.verdict ?? .review,
                          rebuildHint: f.rule?.hint,
                          regenerable: f.rule != nil,
                          targets: [target],
                          size: info.bytes,
                          lastModified: info.newestModification,
                          ruleID: f.rule?.id ?? "orphan")
        if let rule = f.rule {
            c.reasons.append(.ok("\(rule.label): can be recreated with “\(rule.hint)”"))
            if rule.ambiguous {
                c.reasons.append(.info("“\(f.name)” is often build output, but projects sometimes keep real files in it"))
            }
        } else {
            c.reasons.append(.caution("Looks like a dependency folder, but there's no project file next to it"))
        }
        c.projectRoot = f.projectRoot
        c.checkGit = true
        c.requireInactiveProject = true
        c.upgradeIfGitIgnored = f.rule?.ambiguous ?? false
        return c
    }
}
