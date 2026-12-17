import Darwin
import Foundation

// Private to the package. The callers own a closed command vocabulary and
// validate the executable. The transport never resolves PATH, runs a command
// string or accepts an inherited environment.
package enum ChildError: Error { case failed, invalid, timeout }

package enum BarChild {
    private static func vector<Value>(_ args: [String],
                                      _ use: (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) throws -> Value)
        throws -> Value {
        guard args.count < 128, args.allSatisfy({ !$0.utf8.contains(0) && $0.utf8.count <= 4096 })
        else { throw ChildError.invalid }
        var strings = args.map { strdup($0) }
        defer { for pointer in strings { free(pointer) } }
        guard !strings.contains(where: { $0 == nil }) else { throw ChildError.failed }
        strings.append(nil)
        return try strings.withUnsafeMutableBufferPointer { try use($0.baseAddress!) }
    }

    package static func launch(_ path: String, _ arguments: [String], input: Int32? = nil,
                               output: Int32? = nil, detached: Bool = false,
                               receiver: UInt64? = nil, isolatedRoot: String? = nil) throws -> pid_t {
        guard path.hasPrefix("/") else { throw ChildError.invalid }
        var actions: posix_spawn_file_actions_t?
        var attrs: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw ChildError.failed }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawnattr_init(&attrs) == 0 else { throw ChildError.failed }
        defer { posix_spawnattr_destroy(&attrs) }

        func install(_ fd: Int32?, _ at: Int32, _ mode: Int32) -> Bool {
            if let fd {
                return fd > STDERR_FILENO && posix_spawn_file_actions_adddup2(&actions, fd, at) == 0
            }
            return posix_spawn_file_actions_addopen(&actions, at, "/dev/null", mode, 0) == 0
        }
        var defaults: sigset_t = 0, mask: sigset_t = 0
        for signal in [SIGTERM, SIGINT, SIGHUP, SIGPIPE, SIGCHLD] { sigaddset(&defaults, signal) }
        var flags = Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK)
        if detached { flags |= Int16(POSIX_SPAWN_SETSID) }
        guard posix_spawnattr_setflags(&attrs, flags) == 0,
              posix_spawnattr_setsigdefault(&attrs, &defaults) == 0,
              posix_spawnattr_setsigmask(&attrs, &mask) == 0,
              install(input, STDIN_FILENO, O_RDONLY), install(output, STDOUT_FILENO, O_WRONLY),
              install(nil, STDERR_FILENO, O_WRONLY) else { throw ChildError.failed }

        var temp = [CChar](repeating: 0, count: Int(PATH_MAX))
        let size = confstr(_CS_DARWIN_USER_TEMP_DIR, &temp, temp.count)
        guard size > 1 && size <= temp.count else { throw ChildError.failed }
        let directory = String(decoding: temp.prefix(size - 1).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        var env = ["HOME=" + NSHomeDirectory(), "USER=" + NSUserName(), "TMPDIR=" + directory,
                   "PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin", "LC_ALL=C"]
        // The app bundle multiplexes its GUI and CLI. A detached bar has
        // no terminal environment, so require the command-line entrypoint.
        if path == "/Applications/Tailscale.app/Contents/MacOS/Tailscale" {
            env.append("TAILSCALE_BE_CLI=1")
        }
        // Never inherit a terminal's YAZI_ID. Route the private readback to
        // exactly one receiver. Qualification can use a separate DDS socket.
        if receiver != nil || isolatedRoot != nil {
            guard path == "/opt/homebrew/bin/ya" else { throw ChildError.invalid }
            if let receiver {
                guard receiver > 0 else { throw ChildError.invalid }
                env.append("YAZI_ID=" + String(receiver))
            }
            if let root = isolatedRoot {
                guard root.hasPrefix("/private/tmp/hf."), !root.dropFirst(16).contains("/"),
                      !root.contains("..") else { throw ChildError.invalid }
                env = ["HOME=" + root, "TMPDIR=" + root, "XDG_RUNTIME_DIR=" + root,
                       "XDG_CONFIG_HOME=" + root, "YAZI_CONFIG_HOME=" + root,
                       "XDG_CACHE_HOME=" + root, "XDG_STATE_HOME=" + root]
                    + env.filter { !$0.hasPrefix("HOME=") && !$0.hasPrefix("TMPDIR=") }
            }
            env.removeAll { $0 == "LC_ALL=C" }
            env.append("LC_ALL=en_US.UTF-8")
        }
        var pid: pid_t = 0
        let result = try vector([path] + arguments) { argv in
            try vector(env) { vars in posix_spawn(&pid, path, &actions, &attrs, argv, vars) }
        }
        guard result == 0, pid > 1 else { throw ChildError.failed }
        return pid
    }

    package static func capture(_ path: String, _ arguments: [String], timeout: UInt64, limit: Int,
                                emptyOnExit: UInt8? = nil, receiver: UInt64? = nil,
                                isolatedRoot: String? = nil) throws -> Data {
        guard (1...120_000_000_000).contains(timeout), (1...2_097_152).contains(limit)
        else { throw ChildError.invalid }
        var fds: [Int32] = [-1, -1]
        guard pipe(&fds) == 0 else { throw ChildError.failed }
        let source = fds[0]
        defer {
            close(source)
            if fds[1] >= 0 { close(fds[1]) }
        }
        guard source > STDERR_FILENO, fds[1] > STDERR_FILENO,
              fcntl(source, F_SETFL, O_NONBLOCK) == 0 else { throw ChildError.failed }
        let deadline = now + timeout
        let pid = try launch(path, arguments, output: fds[1], receiver: receiver, isolatedRoot: isolatedRoot)
        close(fds[1])
        fds[1] = -1
        return try collect(pid: pid, source: source, deadline: deadline, limit: limit, emptyOnExit: emptyOnExit)
    }

    package static var now: UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) }

    // Only our own direct, unreaped CLI child may be stopped on error.
    // Never send a signal to the bar itself or to any process group.
    package static func collect(pid: pid_t, source: Int32, deadline: UInt64, limit: Int,
                                emptyOnExit: UInt8? = nil) throws -> Data {
        guard pid > 1, source > STDERR_FILENO else { throw ChildError.failed }
        var reaped = false
        var status: Int32 = 0
        defer {
            if !reaped {
                var result: pid_t
                repeat { result = waitpid(pid, &status, WNOHANG) } while result < 0 && errno == EINTR
                if result == 0 {
                    _ = kill(pid, SIGKILL)
                    while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
                }
            }
        }
        var data = Data()
        var bytes = [UInt8](repeating: 0, count: 8192)
        var descriptor = pollfd(fd: source, events: Int16(POLLIN), revents: 0)
        while true {
            let start = now
            guard start < deadline else { throw ChildError.timeout }
            let result = poll(&descriptor, 1, Int32((deadline - start + 999_999) / 1_000_000))
            if result < 0 && errno == EINTR { continue }
            if result == 0 { throw ChildError.timeout }
            guard result > 0 else { throw ChildError.failed }
            let count = read(source, &bytes, bytes.count)
            if count < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            guard count >= 0, count <= limit - data.count else { throw ChildError.invalid }
            if count == 0 { break }
            data.append(contentsOf: bytes.prefix(count))
        }
        while now < deadline {
            let result = waitpid(pid, &status, WNOHANG)
            if result == pid {
                reaped = true
                if let emptyOnExit, emptyOnExit > 0, status == Int32(emptyOnExit) << 8 { return Data() }
                guard status == 0 else { throw ChildError.failed }
                return data
            }
            if result < 0 && errno != EINTR { throw ChildError.failed }
            usleep(500)
        }
        throw ChildError.timeout
    }
}
