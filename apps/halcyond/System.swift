import Darwin
import Foundation
import Operations

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}

enum System {
    struct Output {
        let status: Int32
        let out, err: String
    }

    /// HOME as the environment gives it, so fixtures run against a temporary home.
    static let home = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
    static let path = home + "/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    /// The variables every agent gets, derived when launchd leaves them out. Claude finds its sign-in
    /// only with USER and TMPDIR set. Nothing else from halcyond's environment is passed on.
    static var base: [String: String] {
        let env = ProcessInfo.processInfo.environment
        let account = getpwuid(getuid())
        var temporary = [UInt8](repeating: 0, count: Int(PATH_MAX))
        let length = temporary.withUnsafeMutableBufferPointer { buffer in
            buffer.withMemoryRebound(to: CChar.self) { confstr(_CS_DARWIN_USER_TEMP_DIR, $0.baseAddress, $0.count) }
        }
        let tmp = length > 1 ? String(decoding: temporary.prefix(length - 1), as: UTF8.self) : NSTemporaryDirectory()
        let user: String = env["USER"] ?? account.flatMap { String(validatingCString: $0.pointee.pw_name) } ?? ""
        let shell: String = env["SHELL"] ?? account.flatMap { String(validatingCString: $0.pointee.pw_shell) } ?? "/bin/zsh"
        var out: [String: String] = ["HOME": home, "PATH": path, "LANG": env["LANG"] ?? "en_US.UTF-8", "TMPDIR": env["TMPDIR"] ?? tmp,
                                     "USER": user, "SHELL": shell, "LOGNAME": env["LOGNAME"] ?? user]
        for key in ["LC_ALL", "LC_CTYPE"] { out[key] = env[key] }
        return out
    }

    /// The tmux server's socket name. Fixtures use their own, never the live server.
    static let tmuxSocket = ProcessInfo.processInfo.environment["HALCYON_TMUX"] ?? "halcyon"

    /// Runs a command to completion. Standard error goes through a file, so neither pipe can fill and block.
    static func run(_ arguments: [String], cwd: String? = nil, env: [String: String]? = nil, input: Data? = nil) throws -> Output {
        let task = Process()
        task.executableURL = URL(filePath: "/usr/bin/env")
        task.arguments = arguments
        if let cwd { task.currentDirectoryURL = URL(filePath: cwd, directoryHint: .isDirectory) }
        var environment = env ?? ProcessInfo.processInfo.environment
        if environment["PATH"] == nil { environment["PATH"] = path }
        task.environment = environment
        let output = Pipe()
        let errors = FileManager.default.temporaryDirectory.appending(path: "halcyond-\(UUID().uuidString).err")
        FileManager.default.createFile(atPath: errors.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: errors) }
        task.standardOutput = output
        task.standardError = try FileHandle(forWritingTo: errors)
        let feed = Pipe()
        task.standardInput = input == nil ? FileHandle.nullDevice : feed
        try task.run()
        if let input {
            feed.fileHandleForWriting.write(input)
            try? feed.fileHandleForWriting.close()
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return Output(status: task.terminationStatus, out: String(decoding: data, as: UTF8.self),
                      err: (try? String(contentsOf: errors, encoding: .utf8)) ?? "")
    }

    /// Asks a Codex app-server which account it uses. It answers only while its input stays open, so this holds it open,
    /// for at most 10 seconds.
    static func codexAccount(_ command: [String], env: [String: String]) throws -> [String: Any] {
        let task = Process(), input = Pipe(), output = Pipe()
        task.executableURL = URL(filePath: "/usr/bin/env")
        task.arguments = command
        task.environment = env
        task.standardInput = input
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        // A codex that exits at once must not take halcyond with it.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try task.run()
        let pid = task.processIdentifier
        let limit = DispatchWorkItem { kill(pid, SIGKILL) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: limit)
        defer {
            limit.cancel()
            try? input.fileHandleForWriting.close()
            task.terminate()
            task.waitUntilExit()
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
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 1, log, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        posix_spawn_file_actions_adddup2(&actions, 1, 2)
        posix_spawn_file_actions_addchdir(&actions, cwd)
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        return try spawn(executable, arguments, env: env, actions: &actions, attributes: &attributes)
    }

    static func spawn(_ executable: String, _ arguments: [String], env: [String: String],
                      actions: inout posix_spawn_file_actions_t?, attributes: inout posix_spawnattr_t?) throws -> pid_t {
        // libdispatch blocks signals on its threads, and a spawned process inherits the mask:
        // start every child with no blocked signals and default dispositions, so it can be stopped.
        var flags: Int16 = 0
        posix_spawnattr_getflags(&attributes, &flags)
        posix_spawnattr_setflags(&attributes, flags | Int16(POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))
        var none = sigset_t(), all = sigset_t()
        sigemptyset(&none)
        sigfillset(&all)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setsigdefault(&attributes, &all)
        let argv = ([executable] + arguments).map { strdup($0) } + [nil]
        let envp = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        var pid: pid_t = 0
        let status = posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
        guard status == 0 else { throw Failure("cannot start \(executable): \(String(cString: strerror(status)))") }
        return pid
    }

    static func info(_ pid: pid_t) -> kinfo_proc? {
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

    static func alive(_ pid: pid_t, start: Double?) -> Bool {
        guard pid > 0, let now = started(pid) else { return false }
        guard let start else { return true }
        return abs(now - start) < 0.01
    }

    static func parent(_ pid: pid_t) -> pid_t? {
        guard let info = info(pid) else { return nil }
        let parent = info.kp_eproc.e_ppid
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
        var pid: pid_t = 0
        var size = socklen_t(MemoryLayout<pid_t>.size)
        return getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0 ? pid : nil
    }

    static func which(_ name: String) -> String? {
        path.split(separator: ":").map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static var executable: String {
        URL(filePath: CommandLine.arguments[0]).standardizedFileURL.resolvingSymlinksInPath().path
    }
}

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
