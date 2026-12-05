import AppKit
import Darwin

public struct RunningProcess: Sendable, Hashable {
    public var pid: Int32
    public var name: String
    /// Current working directory, when readable (only for processes of the same user).
    public var cwd: String?
}

/// A snapshot of what's running, taken once per scan.
public struct ProcessSnapshot: Sendable {
    public var processes: [RunningProcess]
    public var runningBundleIDs: Set<String>
    /// Lowercased app names of running GUI apps ("visual studio code", "slack").
    public var runningAppNames: Set<String>

    public init(processes: [RunningProcess], runningBundleIDs: Set<String>, runningAppNames: Set<String>) {
        self.processes = processes
        self.runningBundleIDs = runningBundleIDs
        self.runningAppNames = runningAppNames
    }

    public static let empty = ProcessSnapshot(processes: [], runningBundleIDs: [], runningAppNames: [])

    /// Processes whose working directory is inside `dir` — dev servers, watchers, REPLs, shells.
    public func processes(inside dir: String) -> [RunningProcess] {
        processes.filter { p in p.cwd.map { Paths.isInside($0, dir) } ?? false }
    }

    public func isRunning(processNamed names: [String]) -> RunningProcess? {
        let lower = Set(names.map { $0.lowercased() })
        return processes.first { lower.contains($0.name.lowercased()) }
    }

    public func isAppRunning(bundleID: String) -> Bool {
        runningBundleIDs.contains(bundleID.lowercased())
    }

    /// Takes a snapshot using libproc. No elevated rights needed: we only see our own user's
    /// processes' working directories, which is exactly the set that matters.
    public static func capture() -> ProcessSnapshot {
        let me = getpid()
        var procs: [RunningProcess] = []
        let count = proc_listallpids(nil, 0)
        if count > 0 {
            var pids = [Int32](repeating: 0, count: Int(count) + 64)
            let n = pids.withUnsafeMutableBytes { buf in
                proc_listallpids(buf.baseAddress, Int32(buf.count))
            }
            for pid in pids.prefix(Int(max(n, 0))) where pid > 0 && pid != me {
                var nameBuf = [CChar](repeating: 0, count: 1024)
                proc_name(pid, &nameBuf, UInt32(nameBuf.count))
                let name = String(cString: nameBuf)
                procs.append(RunningProcess(pid: pid, name: name, cwd: cwd(of: pid)))
            }
        }

        var ids = Set<String>()
        var names = Set<String>()
        for app in NSWorkspace.shared.runningApplications {
            if let b = app.bundleIdentifier { ids.insert(b.lowercased()) }
            if let n = app.localizedName { names.insert(n.lowercased()) }
        }
        return ProcessSnapshot(processes: procs, runningBundleIDs: ids, runningAppNames: names)
    }

    private static func cwd(of pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        let r = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size)
        guard r == size else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { raw -> String in
            let chars = raw.bindMemory(to: CChar.self)
            return String(cString: chars.baseAddress!)
        }
        return path.isEmpty || path == "/" ? nil : path
    }
}
