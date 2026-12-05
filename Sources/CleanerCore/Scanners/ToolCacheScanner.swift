import Foundation

struct ToolCacheScanner: Scanner {
    let category = ItemCategory.toolCaches
    static let minimumBytes: Int64 = 5 << 20

    func scan(_ ctx: ScanContext, emit: @escaping Emit) async {
        let home = ctx.homePath
        let claimed = Set(Rules.caches.flatMap { r in r.paths.map { home + "/" + $0 } })

        for rule in Rules.caches {
            if Task.isCancelled { return }
            let existing = rule.paths.map { home + "/" + $0 }.filter { DirectorySizer.exists($0) && !DirectorySizer.isSymlink($0) }
            guard !existing.isEmpty else { continue }
            emit(.progress(category, "Measuring \(rule.label)"))

            if rule.perChild {
                for parent in existing {
                    let children = (try? FileManager.default.contentsOfDirectory(atPath: parent)) ?? []
                    for child in children where !child.hasPrefix(".") {
                        let path = parent + "/" + child
                        if claimed.contains(path) { continue }
                        let (t, info) = Measure.target(path)
                        guard info.bytes >= Self.minimumBytes else { continue }
                        var c = makeCandidate(rule, id: "cache:" + path, title: "\(rule.label) › \(child)",
                                              subtitle: Paths.abbreviate(path), targets: [t], info: info)
                        if rule.id == "dot-cache", Self.importantDotCache.contains(child.lowercased()) {
                            c.reasons.append(.caution("“\(child)” may hold downloaded models or datasets that are slow to fetch again"))
                        }
                        await submit(c, ctx, emit)
                    }
                }
            } else {
                var targets: [Target] = []
                var total = SizeInfo.zero
                for p in existing {
                    let (t, info) = Measure.target(p)
                    targets.append(t)
                    total.bytes += info.bytes
                    total.newestModification = max(total.newestModification ?? .distantPast, info.newestModification ?? .distantPast)
                }
                guard total.bytes >= Self.minimumBytes else { continue }
                let subtitle = targets.count == 1 ? Paths.abbreviate(targets[0].path)
                    : "\(targets.count) folders in \(Paths.abbreviate((targets[0].path as NSString).deletingLastPathComponent))"
                let c = makeCandidate(rule, id: "cache:" + rule.id, title: rule.label, subtitle: subtitle, targets: targets, info: total)
                await submit(c, ctx, emit)
            }
        }

        if Task.isCancelled { return }
        await scanHomebrew(ctx, emit)
        let refs = ToolchainReferences.collect(roots: ctx.projectRoots.map(\.path), home: home)
        await scanNVM(ctx, refs, emit)
        await scanPyenv(ctx, refs, emit)
    }

    static let importantDotCache: Set<String> = ["huggingface", "torch", "whisper", "lm-studio", "ollama", "pip", "keras"]

    private func makeCandidate(_ rule: CacheRule, id: String, title: String, subtitle: String,
                               targets: [Target], info: SizeInfo) -> Candidate {
        var c = Candidate(id: id, title: title, subtitle: subtitle, category: .toolCaches,
                          baseVerdict: rule.verdict, reasons: [rule.verdict == .safe ? .ok(rule.why) : .info(rule.why)],
                          rebuildHint: rule.hint, regenerable: rule.regenerable, targets: targets,
                          size: info.bytes, lastModified: info.newestModification, ruleID: rule.id)
        if let m = info.newestModification {
            c.reasons.append(.info("Last written to \(Format.duration(since: m)) ago"))
        }
        if info.hadPermissionErrors {
            c.reasons.append(.caution("Some files couldn't be read; the size may be underestimated"))
        }
        c.blockingProcesses = rule.blocking
        c.ownerBundleID = rule.ownerBundleID
        c.ownerAppNames = rule.ownerAppNames
        return c
    }

    // MARK: Homebrew — cleaned through `brew cleanup`, never by deleting its files.

    private func scanHomebrew(_ ctx: ScanContext, _ emit: Emit) async {
        guard ctx.isRealHome, let brew = ShellRunner.which("brew") else { return }
        emit(.progress(category, "Asking Homebrew what it would clean up"))
        let dry = await ShellRunner.runAsync(brew, ["cleanup", "--prune=all", "-n"], timeout: 120)
        guard dry.ok else { return }
        let lines = dry.stdout.split(separator: "\n")
        let size = Self.parseBrewSize(dry.stdout)
            ?? DirectorySizer.measure(URL(fileURLWithPath: ctx.homePath + "/Library/Caches/Homebrew")).bytes
        guard size >= Self.minimumBytes else { return }
        var c = Candidate(id: "brew:cleanup", title: "Homebrew downloads & old versions",
                          subtitle: "brew cleanup --prune=all", category: .toolCaches, baseVerdict: .safe,
                          reasons: [.ok("Homebrew removes outdated versions and cached downloads itself; installed formulae stay as they are"),
                                    .info("\(lines.count) entries would be removed (brew cleanup -n)")],
                          rebuildHint: "brew downloads again on next install/upgrade", regenerable: true,
                          targets: [], size: size, ruleID: "homebrew")
        c.action = .command(ShellCommand(brew, ["cleanup", "--prune=all"]))
        c.blockingProcesses = ["brew"]
        await submit(c, ctx, emit)
    }

    /// Parses "This operation would free approximately 1.2GB of disk space."
    static func parseBrewSize(_ s: String) -> Int64? {
        guard let r = s.range(of: #"approximately ([0-9.]+)\s*([KMGT]?B)"#, options: .regularExpression) else { return nil }
        let parts = s[r].replacingOccurrences(of: "approximately ", with: "")
        return ByteParser.parse(parts)
    }

    // MARK: Toolchains

    private func scanNVM(_ ctx: ScanContext, _ refs: ToolchainReferences, _ emit: Emit) async {
        let base = ctx.homePath + "/.nvm/versions/node"
        guard let versions = try? FileManager.default.contentsOfDirectory(atPath: base) else { return }
        let installed = versions.filter { $0.hasPrefix("v") }.sorted { $0.compare($1, options: .numeric) == .orderedAscending }
        let defaultVersion = Self.resolveNVMDefault(home: ctx.homePath, installed: installed)

        for v in installed {
            let path = base + "/" + v
            let (t, info) = Measure.target(path)
            var c = Candidate(id: "nvm:" + v, title: "Node.js \(v) (nvm)", subtitle: Paths.abbreviate(path),
                              category: .toolCaches, baseVerdict: .review, rebuildHint: "nvm install \(v)",
                              regenerable: true, targets: [t], size: info.bytes, lastModified: info.newestModification,
                              ruleID: "nvm-version")
            let users = refs.node.filter { Self.versionMatches(installed: v, requested: $0.version) }
            if v == defaultVersion {
                c.baseVerdict = .protected
                c.reasons.append(.block("This is your default Node.js version (nvm alias default)"))
            } else if !users.isEmpty {
                c.baseVerdict = .protected
                let where_ = users.prefix(3).map { "\(Paths.abbreviate($0.file))" }.joined(separator: ", ")
                c.reasons.append(.block("Required by \(where_)"))
            } else {
                c.reasons.append(.info("Not referenced by any .nvmrc, .node-version or .tool-versions in your project folders"))
            }
            let globals = ((try? FileManager.default.contentsOfDirectory(atPath: path + "/lib/node_modules")) ?? [])
                .filter { !["npm", "corepack", ".package-lock.json"].contains($0) && !$0.hasPrefix(".") }
            if !globals.isEmpty {
                c.reasons.append(.caution("Has globally installed packages: \(globals.prefix(5).joined(separator: ", "))"))
            }
            c.blockingProcesses = []
            await submit(c, ctx, emit)
        }
    }

    private func scanPyenv(_ ctx: ScanContext, _ refs: ToolchainReferences, _ emit: Emit) async {
        let base = ctx.homePath + "/.pyenv/versions"
        guard let versions = try? FileManager.default.contentsOfDirectory(atPath: base) else { return }
        let global = Set(((try? String(contentsOfFile: ctx.homePath + "/.pyenv/version", encoding: .utf8)) ?? "")
            .split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) })

        for v in versions where !v.hasPrefix(".") {
            let path = base + "/" + v
            if DirectorySizer.isSymlink(path) { continue } // pyenv-virtualenv aliases
            let (t, info) = Measure.target(path)
            var c = Candidate(id: "pyenv:" + v, title: "Python \(v) (pyenv)", subtitle: Paths.abbreviate(path),
                              category: .toolCaches, baseVerdict: .review, rebuildHint: "pyenv install \(v)",
                              regenerable: true, targets: [t], size: info.bytes, lastModified: info.newestModification,
                              ruleID: "pyenv-version")
            let users = refs.python.filter { Self.versionMatches(installed: v, requested: $0.version) }
            if global.contains(v) {
                c.baseVerdict = .protected
                c.reasons.append(.block("This is your global pyenv Python version"))
            } else if !users.isEmpty {
                c.baseVerdict = .protected
                let where_ = users.prefix(3).map { "\(Paths.abbreviate($0.file))" }.joined(separator: ", ")
                c.reasons.append(.block("Used by \(where_)"))
            } else {
                c.reasons.append(.info("Not referenced by any .python-version, .tool-versions or virtualenv in your project folders"))
            }
            await submit(c, ctx, emit)
        }
    }

    static func resolveNVMDefault(home: String, installed: [String]) -> String? {
        var alias = "default"
        for _ in 0..<4 {
            guard let raw = try? String(contentsOfFile: home + "/.nvm/alias/" + alias, encoding: .utf8) else { break }
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.hasPrefix("lts/") || FileManager.default.fileExists(atPath: home + "/.nvm/alias/" + value) {
                alias = value
                continue
            }
            if value == "node" || value == "stable" { return installed.last }
            return installed.last { versionMatches(installed: $0, requested: value) }
        }
        // Couldn't resolve: protect the newest, which is what `nvm use default` most likely picks.
        return installed.last
    }

    /// "v20.11.1" matches "20", "v20", "20.11", "20.11.1".
    static func versionMatches(installed: String, requested: String) -> Bool {
        let i = installed.hasPrefix("v") ? String(installed.dropFirst()) : installed
        var r = requested.trimmingCharacters(in: .whitespaces)
        if r.hasPrefix("v") { r.removeFirst() }
        if r.isEmpty { return false }
        return i == r || i.hasPrefix(r + ".")
    }
}

/// Which toolchain versions your projects ask for.
struct ToolchainReferences: Sendable {
    struct Ref: Sendable { var version: String; var file: String }
    var node: [Ref] = []
    var python: [Ref] = []

    static func collect(roots: [String], home: String) -> ToolchainReferences {
        var refs = ToolchainReferences()
        for f in [".nvmrc", ".node-version", ".python-version", ".tool-versions"] {
            read(home + "/" + f, into: &refs)
        }
        for root in roots { walk(Paths.real(root), depth: 0, refs: &refs) }
        return refs
    }

    private static func walk(_ dir: String, depth: Int, refs: inout ToolchainReferences) {
        guard depth <= 4, let entries = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return }
        for name in entries {
            let path = dir + "/" + name
            switch name {
            case ".nvmrc", ".node-version", ".python-version", ".tool-versions":
                read(path, into: &refs)
            case ".venv", "venv", "env":
                // A virtualenv points at the interpreter it was created from; removing that breaks it.
                if let cfg = try? String(contentsOfFile: path + "/pyvenv.cfg", encoding: .utf8),
                   let line = cfg.split(separator: "\n").first(where: { $0.hasPrefix("home") }),
                   let r = line.range(of: "/.pyenv/versions/") {
                    let rest = line[r.upperBound...]
                    let v = rest.split(separator: "/").first.map(String.init) ?? ""
                    if !v.isEmpty { refs.python.append(Ref(version: v, file: path)) }
                }
            default:
                guard DirectorySizer.isDirectory(path), !Rules.doNotDescend.contains(name),
                      !["node_modules", "target", "build", "dist", "Pods", "vendor"].contains(name) else { continue }
                walk(path, depth: depth + 1, refs: &refs)
            }
        }
    }

    private static func read(_ file: String, into refs: inout ToolchainReferences) {
        guard let s = try? String(contentsOfFile: file, encoding: .utf8) else { return }
        let name = (file as NSString).lastPathComponent
        for raw in s.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            switch name {
            case ".nvmrc", ".node-version": refs.node.append(Ref(version: line, file: file))
            case ".python-version": refs.python.append(Ref(version: line, file: file))
            case ".tool-versions":
                let parts = line.split(separator: " ").map(String.init)
                guard parts.count >= 2 else { continue }
                for v in parts.dropFirst() {
                    if ["nodejs", "node"].contains(parts[0]) { refs.node.append(Ref(version: v, file: file)) }
                    if parts[0] == "python" { refs.python.append(Ref(version: v, file: file)) }
                }
            default: break
            }
        }
    }
}

/// Parses Docker/Homebrew style sizes ("1.2GB", "512kB", "0B").
enum ByteParser {
    static func parse(_ s: String) -> Int64? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard let r = t.range(of: #"^([0-9]+(?:\.[0-9]+)?)\s*([kKMGTP]?i?B)"#, options: .regularExpression) else { return nil }
        let m = String(t[r])
        let num = Double(m.prefix { "0123456789.".contains($0) }) ?? 0
        let unit = m.drop { "0123456789. ".contains($0) }.uppercased()
        let mult: Double
        switch unit.first {
        case "K": mult = 1e3
        case "M": mult = 1e6
        case "G": mult = 1e9
        case "T": mult = 1e12
        case "P": mult = 1e15
        default: mult = 1
        }
        return Int64(num * mult)
    }
}
