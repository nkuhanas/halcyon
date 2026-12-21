import Foundation
import Operations
import ProcessLaunch

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}

enum System {
    /// HOME as the environment gives it, so fixtures run against a temporary home.
    static let home = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
    static let path = home + "/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    /// The variables every agent gets, derived when launchd leaves them out. Claude finds its sign-in
    /// only with USER and TMPDIR set. Nothing else from halcyond's environment is passed on.
    static var base: [String: String] {
        let env = ProcessInfo.processInfo.environment
        let account = getpwuid(getuid())
        #if os(Linux)
        let tmp = "/tmp"
        #else
        var temporary = [UInt8](repeating: 0, count: Int(PATH_MAX))
        let length = temporary.withUnsafeMutableBufferPointer { buffer in
            buffer.withMemoryRebound(to: CChar.self) { confstr(_CS_DARWIN_USER_TEMP_DIR, $0.baseAddress, $0.count) }
        }
        let tmp = length > 1 ? String(decoding: temporary.prefix(length - 1), as: UTF8.self) : NSTemporaryDirectory()
        #endif
        let user: String = env["USER"] ?? account.flatMap { String(validatingCString: $0.pointee.pw_name) } ?? ""
        let shell: String = env["SHELL"] ?? account.flatMap { String(validatingCString: $0.pointee.pw_shell) } ?? "/bin/sh"
        var out: [String: String] = ["HOME": home, "PATH": path, "LANG": env["LANG"] ?? "en_US.UTF-8", "TMPDIR": env["TMPDIR"] ?? tmp,
                                     "USER": user, "SHELL": shell, "LOGNAME": env["LOGNAME"] ?? user]
        for key in ["LC_ALL", "LC_CTYPE"] { out[key] = env[key] }
        return out
    }

    /// The tmux server's socket name. Fixtures use their own, never the live server.
    static let tmuxSocket = ProcessInfo.processInfo.environment["HALCYON_TMUX"] ?? "halcyon"

    static func run(_ arguments: [String], cwd: String? = nil, env: [String: String]? = nil, input: Data? = nil) throws -> Platform.Output {
        var environment = env ?? ProcessInfo.processInfo.environment
        if environment["PATH"] == nil { environment["PATH"] = path }
        return try Platform.run(arguments, cwd: cwd, env: environment, input: input)
    }

    /// Asks a Codex app-server which account it uses. It answers only while its input stays open, so this holds it open,
    /// for at most 10 seconds.
    static func codexAccount(_ command: [String], env: [String: String]) throws -> [String: Any] {
        let input = Pipe(), output = Pipe()
        var actions = Platform.spawnActions(), attributes = Platform.spawnAttributes(0)
        defer { posix_spawn_file_actions_destroy(&actions); posix_spawnattr_destroy(&attributes) }
        posix_spawn_file_actions_adddup2(&actions, input.fileHandleForReading.fileDescriptor, 0)
        posix_spawn_file_actions_adddup2(&actions, output.fileHandleForWriting.fileDescriptor, 1)
        posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)
        // A codex that exits at once must not take halcyond with it.
        Platform.surviveClosed(input.fileHandleForWriting.fileDescriptor, pipe: true)
        let pid = try Platform.spawn("/usr/bin/env", command, env: env, actions: &actions, attributes: &attributes)
        try? input.fileHandleForReading.close()
        try? output.fileHandleForWriting.close()
        let limit = DispatchWorkItem { kill(pid, SIGKILL) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: limit)
        defer {
            try? input.fileHandleForWriting.close()
            kill(pid, SIGTERM)
            // The limit still ends one that ignores this, and must not reach a reused PID.
            _ = Platform.wait(pid)
            limit.cancel()
        }
        let messages = CodexWire.initialize(1) + CodexWire.notification("initialized") + CodexWire.request(2, "account/read", [:])
        try input.fileHandleForWriting.write(contentsOf: Data(messages.utf8))
        var buffer = Data()
        while case let data = output.fileHandleForReading.availableData, !data.isEmpty {
            buffer.append(data)
            while let end = buffer.firstIndex(of: 0x0A) {
                let reply = jsonObject(String(decoding: buffer[..<end], as: UTF8.self))
                buffer.removeSubrange(...end)
                if (reply["id"] as? NSNumber)?.intValue == 2 { return (reply["result"] as? [String: Any])?["account"] as? [String: Any] ?? [:] }
            }
        }
        throw Failure("codex did not report its account")
    }

    /// Runs a command and returns its output, or throws its error output.
    @discardableResult
    static func check(_ arguments: [String], cwd: String? = nil, env: [String: String]? = nil) throws -> String {
        let result = try run(arguments, cwd: cwd, env: env)
        guard result.status == 0 else {
            let reason = result.err.trimmingCharacters(in: .whitespacesAndNewlines)
            throw Failure("\(arguments.prefix(2).joined(separator: " ")) failed: \(reason.isEmpty ? "status \(result.status)" : reason)")
        }
        return result.out
    }

    /// Starts a process in its own session, so it outlives halcyond. Its output goes to files.
    static func detach(_ executable: String, _ arguments: [String], env: [String: String], cwd: String, log: String) throws -> pid_t {
        var actions = Platform.spawnActions()
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 1, log, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        posix_spawn_file_actions_adddup2(&actions, 1, 2)
        Platform.changeFolder(&actions, cwd)
        var attributes = Platform.spawnAttributes(Platform.newSession)
        defer { posix_spawnattr_destroy(&attributes) }
        return try Platform.spawn(executable, arguments, env: env, actions: &actions, attributes: &attributes)
    }

    #if os(Linux)
    /// Fields of /proc/<pid>/stat from the state on. The name before them can hold spaces and brackets.
    private static func stat(_ pid: pid_t) -> [Substring]? {
        guard let text = try? String(contentsOfFile: "/proc/\(pid)/stat", encoding: .utf8), let end = text.lastIndex(of: ")") else { return nil }
        let fields = text[text.index(after: end)...].split(separator: " ")
        // A finished process stays listed until its parent collects it.
        return fields.count > 19 && fields[0] != "Z" ? fields : nil
    }

    /// Process start time in seconds since boot, to tell a live process from a reused PID.
    static func started(_ pid: pid_t) -> Double? { stat(pid).flatMap { Double($0[19]) }.map { $0 / 100 } }
    #else
    private static func info(_ pid: pid_t) -> kinfo_proc? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid else { return nil }
        return info
    }

    /// Process start time, to tell a live process from a reused PID.
    static func started(_ pid: pid_t) -> Double? {
        guard let info = info(pid) else { return nil }
        let time = info.kp_proc.p_un.__p_starttime
        return Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000
    }
    #endif

    static func alive(_ pid: pid_t, start: Double?) -> Bool {
        guard pid > 0, let now = started(pid) else { return false }
        guard let start else { return true }
        return abs(now - start) < 0.01
    }

    static func parent(_ pid: pid_t) -> pid_t? {
        #if os(Linux)
        let parent = stat(pid).flatMap { pid_t($0[1]) } ?? 0
        #else
        let parent = info(pid)?.kp_eproc.e_ppid ?? 0
        #endif
        return parent > 1 ? parent : nil
    }

    /// The process and its ancestors, nearest first.
    static func ancestry(_ pid: pid_t) -> [pid_t] {
        var chain: [pid_t] = [], current: pid_t? = pid
        while let p = current, chain.count < 64 {
            chain.append(p)
            current = parent(p)
        }
        return chain
    }

    static func peer(_ fd: Int32) -> pid_t? {
        #if os(Linux)
        Platform.peer(fd)
        #else
        var pid: pid_t = 0
        var size = socklen_t(MemoryLayout<pid_t>.size)
        return getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0 ? pid : nil
        #endif
    }

    // MARK: Watching

    /// Calls back when a file or folder changes, until the source is cancelled.
    static func watch(_ path: String, _ changed: @escaping @MainActor () -> Void) -> (any DispatchSourceProtocol)? {
        #if os(Linux)
        // shortcut: looks five times a second while an attempt runs. Use inotify if a machine runs dozens at once.
        nonisolated(unsafe) var last = ""
        return poll {
            let now = (try? FileManager.default.attributesOfItem(atPath: path)).map { "\($0[.size] ?? 0) \(($0[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)" } ?? ""
            if now != last { last = now; changed() }
        }
        #else
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend], queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { changed() } }
        source.setCancelHandler { close(fd) }
        source.resume()
        return source
        #endif
    }

    /// Calls back once when a process ends.
    static func watch(_ pid: pid_t, _ ended: @escaping @MainActor () -> Void) -> any DispatchSourceProtocol {
        #if os(Linux)
        nonisolated(unsafe) var done = false
        return poll { if !done, started(pid) == nil { done = true; ended() } }
        #else
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { ended() } }
        source.resume()
        return source
        #endif
    }

    #if os(Linux)
    private static func poll(_ look: @escaping @MainActor () -> Void) -> any DispatchSourceProtocol {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: 0.2, leeway: .milliseconds(50))
        timer.setEventHandler { MainActor.assumeIsolated { look() } }
        timer.resume()
        return timer
    }
    #endif

    static func which(_ name: String) -> String? {
        path.split(separator: ":").map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static var executable: String {
        URL(filePath: CommandLine.arguments[0]).standardizedFileURL.resolvingSymlinksInPath().path
    }
}

// The daemon's own methods have the plain names.
func socketAccept(_ fd: Int32) -> Int32 { accept(fd, nil, nil) }
func socketListen(_ fd: Int32) -> Int32 { listen(fd, 32) }
func socketRead(_ fd: Int32, _ chunk: inout [UInt8]) -> Int { read(fd, &chunk, chunk.count) }

#if os(Linux)
// The Mac's event journal feeds its own apps. Here standard error goes to systemd's journal.
enum Severity: String { case info, warning, error }
enum ActivityEvent: String { case jobStarted, jobEnded, escalationRaised, limitChanged }
enum Cause: String { case none, failed, lost }
enum Activity {
    static func record(_ level: Severity, _ event: ActivityEvent, _ reason: Cause) {
        FileHandle.standardError.write(Data("\(level) · \(event)\(reason == .none ? "" : " · \(reason)")\n".utf8))
    }
}
#endif

extension FileManager {
    func folder(_ url: URL) throws -> URL {
        try createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return url
    }
}

func readJSON(_ url: URL) -> [String: Any]? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
}

func writeJSON(_ value: Any, _ url: URL) throws {
    guard JSONSerialization.isValidJSONObject(value) else { throw Failure("not JSON: \(url.lastPathComponent)") }
    let data = try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    try (data + Data("\n".utf8)).write(to: url, options: .atomic)
}

func append(_ line: String, _ url: URL) {
    guard let handle = FileHandle(forWritingAtPath: url.path) ?? {
        FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        return FileHandle(forWritingAtPath: url.path)
    }() else { return }
    handle.seekToEndOfFile()
    handle.write(Data((line.hasSuffix("\n") ? line : line + "\n").utf8))
    try? handle.close()
}
