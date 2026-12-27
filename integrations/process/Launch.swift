import Foundation
import Operations
#if os(Linux)
import CLinux
#endif

// Starts programs for halcyond and the `halcyon` command, the same way on macOS and Linux.

#if os(Linux)
package typealias SpawnActions = posix_spawn_file_actions_t
package typealias SpawnAttributes = posix_spawnattr_t
#else
package typealias SpawnActions = posix_spawn_file_actions_t?
package typealias SpawnAttributes = posix_spawnattr_t?
#endif

package struct PlatformError: Error, CustomStringConvertible {
    package let description: String
}

extension Platform {
    package struct Output: Sendable {
        package let status: Int32
        package let out, err: String
    }

    /// Runs a command to completion. Standard error goes through a file, so neither pipe can fill and block.
    /// Not Foundation's launcher: on Linux that also waits for whatever the command leaves running, such as a tmux server.
    package static func run(_ arguments: [String], cwd: String? = nil, env: [String: String] = ProcessInfo.processInfo.environment,
                            input: Data? = nil, detached: Bool = false) throws -> Output {
        let output = Pipe(), feed = Pipe()
        let errors = FileManager.default.temporaryDirectory.appending(path: "halcyon-\(UUID().uuidString).err")
        defer { try? FileManager.default.removeItem(at: errors) }
        var actions = spawnActions(), attributes = spawnAttributes(detached ? newSession : 0)
        defer { posix_spawn_file_actions_destroy(&actions); posix_spawnattr_destroy(&attributes) }
        if input == nil {
            posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        } else {
            surviveClosed(feed.fileHandleForWriting.fileDescriptor, pipe: true)
            posix_spawn_file_actions_adddup2(&actions, feed.fileHandleForReading.fileDescriptor, 0)
        }
        posix_spawn_file_actions_adddup2(&actions, output.fileHandleForWriting.fileDescriptor, 1)
        posix_spawn_file_actions_addopen(&actions, 2, errors.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        if let cwd { changeFolder(&actions, cwd) }
        let pid = try spawn("/usr/bin/env", arguments, env: env, actions: &actions, attributes: &attributes)
        try? feed.fileHandleForReading.close()
        try? output.fileHandleForWriting.close()
        if let input {
            try? feed.fileHandleForWriting.write(contentsOf: input)
            try? feed.fileHandleForWriting.close()
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        return Output(status: wait(pid), out: String(decoding: data, as: UTF8.self),
                      err: (try? String(contentsOf: errors, encoding: .utf8)) ?? "")
    }

    /// Collects a child and returns its exit status, or 128 plus the signal that ended it.
    package static func wait(_ pid: pid_t) -> Int32 {
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 { guard errno == EINTR else { return 127 } }
        return status & 0x7F == 0 ? status >> 8 & 0xFF : 128 + (status & 0x7F)
    }

    package static func spawn(_ executable: String, _ arguments: [String], env: [String: String],
                              actions: inout SpawnActions, attributes: inout SpawnAttributes) throws -> pid_t {
        // libdispatch blocks signals on its threads, and a spawned process inherits the mask:
        // start every child with no blocked signals and default dispositions, so it can be stopped.
        closeOthers(&actions, &attributes)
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
        guard status == 0 else { throw PlatformError(description: "cannot start \(executable): \(String(cString: strerror(status)))") }
        return pid
    }

    /// Starts a command on this terminal. It stays in this process's group, so the terminal lets it read the keyboard;
    /// Foundation's launcher gives a child its own.
    package static func foreground(_ arguments: [String]) throws -> pid_t {
        var actions = spawnActions(), attributes = spawnAttributes(0)
        defer { posix_spawn_file_actions_destroy(&actions); posix_spawnattr_destroy(&attributes) }
        #if !os(Linux)
        for fd: Int32 in [0, 1] { posix_spawn_file_actions_addinherit_np(&actions, fd) }
        #endif
        var env = ProcessInfo.processInfo.environment
        env["TMUX"] = nil
        return try spawn("/usr/bin/env", arguments, env: env, actions: &actions, attributes: &attributes)
    }

    package static func spawnActions() -> SpawnActions {
        #if os(Linux)
        var actions = SpawnActions()
        #else
        var actions: SpawnActions = nil
        #endif
        posix_spawn_file_actions_init(&actions)
        return actions
    }

    package static func spawnAttributes(_ flags: Int32) -> SpawnAttributes {
        #if os(Linux)
        var attributes = SpawnAttributes()
        #else
        var attributes: SpawnAttributes = nil
        #endif
        posix_spawnattr_init(&attributes)
        posix_spawnattr_setflags(&attributes, Int16(flags))
        return attributes
    }

    package static func changeFolder(_ actions: inout SpawnActions, _ path: String) {
        #if os(Linux)
        posix_spawn_file_actions_addchdir_np(&actions, path)
        #else
        posix_spawn_file_actions_addchdir(&actions, path)
        #endif
    }

    /// The child keeps standard input, output and error, and no other descriptor. Add this last.
    package static func closeOthers(_ actions: inout SpawnActions, _ attributes: inout SpawnAttributes) {
        #if os(Linux)
        posix_spawn_file_actions_addclosefrom_np(&actions, 3)
        #else
        var flags: Int16 = 0
        posix_spawnattr_getflags(&attributes, &flags)
        posix_spawnattr_setflags(&attributes, flags | Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))
        posix_spawn_file_actions_addinherit_np(&actions, 2)
        #endif
    }

    /// The child leads its own session, so it outlives this process.
    package static var newSession: Int32 {
        #if os(Linux)
        Int32(LINUX_SPAWN_SETSID)
        #else
        Int32(POSIX_SPAWN_SETSID)
        #endif
    }
}
