import Foundation

/// Docker keeps its data inside a VM disk image, so files are never touched directly;
/// everything goes through the docker CLI, and only things Docker itself calls unused are offered.
struct DockerScanner: Scanner {
    let category = ItemCategory.docker

    func scan(_ ctx: ScanContext, emit: @escaping Emit) async {
        guard ctx.isRealHome else { return }
        guard let docker = ShellRunner.which("docker") else {
            emit(.note(category, CategoryNote(.info, "Docker CLI not found. Nothing to do here.")))
            return
        }
        emit(.progress(category, "Asking Docker for disk usage"))
        let ping = await ShellRunner.runAsync(docker, ["info", "--format", "{{json .ServerVersion}}"], timeout: 8)
        guard ping.ok, !ping.stdout.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\"", with: "").isEmpty else {
            emit(.note(category, CategoryNote(.warning, "The Docker daemon isn't running. Start Docker Desktop (or OrbStack/Colima) and scan again to see what Docker can free.")))
            return
        }

        let df = Self.jsonLines(await ShellRunner.runAsync(docker, ["system", "df", "--format", "{{json .}}"], timeout: 60).stdout)
        func reclaimable(_ type: String) -> Int64 {
            guard let row = df.first(where: { ($0["Type"] as? String) == type }),
                  let s = row["Reclaimable"] as? String else { return 0 }
            return ByteParser.parse(s) ?? 0
        }

        // Build cache: pure cache.
        let buildCache = reclaimable("Build Cache")
        if buildCache > 0 {
            var c = command(docker, ["builder", "prune", "-f"], id: "docker:buildcache", title: "Build cache",
                            subtitle: "docker builder prune", size: buildCache, verdict: .safe)
            c.reasons = [.ok("Intermediate layers from docker build; rebuilt automatically, builds may be slower the first time")]
            c.rebuildHint = "recreated by the next docker build"
            c.regenerable = true
            await submit(c, ctx, emit)
        }

        // Dangling images: untagged leftovers of rebuilt images.
        let dangling = Self.jsonLines(await ShellRunner.runAsync(docker, ["images", "--filter", "dangling=true", "--format", "{{json .}}"], timeout: 60).stdout)
        if !dangling.isEmpty {
            let size = dangling.compactMap { ($0["Size"] as? String).flatMap(ByteParser.parse) }.reduce(0, +)
            var c = command(docker, ["image", "prune", "-f"], id: "docker:dangling", title: "Dangling images (\(dangling.count))",
                            subtitle: "docker image prune", size: size, verdict: .safe)
            c.reasons = [.ok("Untagged <none> images left over when an image was rebuilt; nothing refers to them"),
                         .info("Size is an estimate; layers shared with other images aren't freed")]
            c.regenerable = true
            await submit(c, ctx, emit)
        }

        // Unused images (no container uses them): could be needed again, slow to pull.
        let unused = reclaimable("Images")
        if unused > 0 {
            var c = command(docker, ["image", "prune", "-a", "-f"], id: "docker:unused-images", title: "Unused images",
                            subtitle: "docker image prune -a", size: unused, verdict: .review)
            c.reasons = [.caution("Images not used by any container, including ones you pulled on purpose. They must be pulled or built again"),
                         .info("Images used by stopped containers are kept")]
            c.rebuildHint = "docker pull / docker build"
            c.regenerable = true
            await submit(c, ctx, emit)
        }

        // Stopped containers, one by one.
        let containers = Self.jsonLines(await ShellRunner.runAsync(docker, ["ps", "-a", "--size", "--filter", "status=exited",
                                                                 "--filter", "status=created", "--format", "{{json .}}"], timeout: 60).stdout)
        for row in containers {
            guard let id = row["ID"] as? String else { continue }
            let name = (row["Names"] as? String) ?? id
            let image = (row["Image"] as? String) ?? "?"
            let status = (row["Status"] as? String) ?? ""
            let size = ((row["Size"] as? String).flatMap { ByteParser.parse($0) }) ?? 0
            var c = command(docker, ["rm", id], id: "docker:container:" + id, title: "Container \(name)",
                            subtitle: "\(image) · \(status)", size: size, verdict: .review)
            c.reasons = [.caution("Stopped container. Anything written inside it (outside volumes) is lost when removed"),
                         .info("Image: \(image)")]
            await submit(c, ctx, emit)
        }

        // Volumes not attached to any container: may hold database data. Always review.
        let volumes = Self.jsonLines(await ShellRunner.runAsync(docker, ["volume", "ls", "-f", "dangling=true", "--format", "{{json .}}"], timeout: 30).stdout)
        if !volumes.isEmpty {
            let sizes = await Self.volumeSizes(docker)
            for row in volumes {
                guard let name = row["Name"] as? String else { continue }
                var c = command(docker, ["volume", "rm", name], id: "docker:volume:" + name, title: "Volume \(name)",
                                subtitle: "not attached to any container", size: sizes[name] ?? 0, verdict: .review)
                c.reasons = [.caution("Volumes often contain databases or uploaded files; this data can't be recreated"),
                             .info("No container currently uses it")]
                if Self.looksAnonymous(name) {
                    c.reasons.append(.info("Anonymous volume (random name), usually created implicitly by an image"))
                }
                await submit(c, ctx, emit)
            }
        }
        emit(.note(category, CategoryNote(.info, "Docker Desktop returns freed space to macOS gradually; the disk image may shrink a few minutes later.")))
    }

    private func command(_ docker: String, _ args: [String], id: String, title: String, subtitle: String,
                         size: Int64, verdict: Verdict) -> Candidate {
        var c = Candidate(id: id, title: title, subtitle: subtitle, category: .docker, baseVerdict: verdict,
                          regenerable: false, targets: [], size: size, ruleID: id.components(separatedBy: ":").prefix(2).joined(separator: ":"))
        c.action = .command(ShellCommand(docker, args))
        return c
    }

    static func looksAnonymous(_ name: String) -> Bool {
        name.count == 64 && name.allSatisfy { $0.isHexDigit }
    }

    static func jsonLines(_ s: String) -> [[String: Any]] {
        s.split(separator: "\n").compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any]
        }
    }

    static func volumeSizes(_ docker: String) async -> [String: Int64] {
        let r = await ShellRunner.runAsync(docker, ["system", "df", "-v", "--format", "{{json .}}"], timeout: 60)
        guard let obj = jsonLines(r.stdout).first, let vols = obj["Volumes"] as? [[String: Any]] else { return [:] }
        var out: [String: Int64] = [:]
        for v in vols {
            if let n = v["Name"] as? String, let s = v["Size"] as? String, let b = ByteParser.parse(s) { out[n] = b }
        }
        return out
    }
}
