import Foundation

public struct ShellResult: Sendable {
    public var status: Int32
    public var stdout: String
    public var stderr: String
    public var timedOut: Bool
    public var ok: Bool { status == 0 && !timedOut }
}

public enum ShellRunner {
    /// GUI apps start with a minimal PATH, so look for developer tools in the usual places.
    static let searchPath = [
        "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin",
        NSHomeDirectory() + "/.docker/bin",
        "/Applications/Docker.app/Contents/Resources/bin",
        "/Applications/OrbStack.app/Contents/MacOS/xbin",
    ]

    public static func which(_ tool: String) -> String? {
        if tool.hasPrefix("/") { return FileManager.default.isExecutableFile(atPath: tool) ? tool : nil }
        for dir in searchPath {
            let p = dir + "/" + tool
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    /// Runs a process synchronously with a timeout.
    ///
    /// Pipes are drained on dedicated `Thread`s, not on `DispatchQueue.global()`: when this is
    /// called from Swift concurrency, the waiting cooperative threads and GCD's global queues
    /// share the same limited worker pool, and readers queued there may never get to run
    /// (every call then hits its timeout). Prefer `runAsync` from async code.
    public static func run(_ executable: String, _ arguments: [String], cwd: URL? = nil,
                           timeout: TimeInterval = 30) -> ShellResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        if let cwd { p.currentDirectoryURL = cwd }
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = (searchPath + [env["PATH"] ?? ""]).joined(separator: ":")
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        env["GIT_OPTIONAL_LOCKS"] = "0"
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice

        do { try p.run() } catch {
            return ShellResult(status: -1, stdout: "", stderr: error.localizedDescription, timedOut: false)
        }

        final class Box: @unchecked Sendable { var data = Data() }
        let outBox = Box(), errBox = Box()
        let done = DispatchSemaphore(value: 0)
        Thread { outBox.data = out.fileHandleForReading.readDataToEndOfFile(); done.signal() }.start()
        Thread { errBox.data = err.fileHandleForReading.readDataToEndOfFile(); done.signal() }.start()

        let deadline = DispatchTime.now() + timeout
        var timedOut = false
        for _ in 0..<2 where done.wait(timeout: deadline) == .timedOut {
            timedOut = true
            p.terminate()
            break
        }
        if timedOut {
            _ = done.wait(timeout: .now() + 2)
            _ = done.wait(timeout: .now() + 2)
        }
        p.waitUntilExit()
        return ShellResult(status: p.terminationStatus,
                           stdout: String(decoding: outBox.data, as: UTF8.self),
                           stderr: String(decoding: errBox.data, as: UTF8.self),
                           timedOut: timedOut)
    }

    /// Same as `run`, but waits on a dedicated thread so no Swift-concurrency thread is blocked.
    public static func runAsync(_ executable: String, _ arguments: [String], cwd: URL? = nil,
                                timeout: TimeInterval = 30) async -> ShellResult {
        await withCheckedContinuation { cont in
            Thread { cont.resume(returning: run(executable, arguments, cwd: cwd, timeout: timeout)) }.start()
        }
    }

    public static func runAsync(_ command: ShellCommand, timeout: TimeInterval = 600) async -> ShellResult {
        await runAsync(command.executable, command.arguments, timeout: timeout)
    }

    public static func run(_ command: ShellCommand, timeout: TimeInterval = 600) -> ShellResult {
        run(command.executable, command.arguments, timeout: timeout)
    }
}
