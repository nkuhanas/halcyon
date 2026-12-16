import CryptoKit
import Darwin
import Foundation

// The live boundary is an argument vector to one qualified SketchyBar client.
// Its child has no inherited shell command, working input, or writable files.
package struct SketchyBar: BarExchange {
    private static let binary = "/opt/homebrew/Cellar/sketchybar/2.24.0/bin/sketchybar"
    private static let digest = "7491ef79de3e650a9037a69ed091b35689078c6e9ae661d770e1aa8f63d4c2b3"
    private let identity: stat

    package init() throws {
        var value = stat()
        let path = Self.binary
        guard lstat(path, &value) == 0, value.st_mode & S_IFMT == S_IFREG,
              value.st_mode & 0o022 == 0, value.st_uid == getuid() || value.st_uid == 0,
              (1...4_194_304).contains(value.st_size), access(path, X_OK) == 0,
              let bytes = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe),
              SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == Self.digest
        else { throw BarError.unsupported }
        identity = value
    }

    private func vector<Value>(_ args: [String],
                               _ use: (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) throws -> Value) throws -> Value {
        var strings = args.map { strdup($0) }
        defer { for pointer in strings { free(pointer) } }
        guard !strings.contains(where: { $0 == nil }) else { throw BarError.failed }
        strings.append(nil)
        return try strings.withUnsafeMutableBufferPointer { try use($0.baseAddress!) }
    }

    private func launch(_ request: BarRequest, output: Int32) throws -> pid_t {
        let path = Self.binary
        var value = stat()
        guard lstat(path, &value) == 0, value.st_dev == identity.st_dev, value.st_ino == identity.st_ino,
              value.st_size == identity.st_size, value.st_ctimespec.tv_sec == identity.st_ctimespec.tv_sec,
              value.st_ctimespec.tv_nsec == identity.st_ctimespec.tv_nsec else { throw BarError.unsupported }
        var actions: posix_spawn_file_actions_t?
        var attrs: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw BarError.failed }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawnattr_init(&attrs) == 0 else { throw BarError.failed }
        defer { posix_spawnattr_destroy(&attrs) }
        guard posix_spawnattr_setflags(&attrs, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0,
              posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0) == 0,
              posix_spawn_file_actions_adddup2(&actions, output, STDOUT_FILENO) == 0,
              posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0) == 0
        else { throw BarError.failed }
        let env = ["HOME=" + NSHomeDirectory(), "USER=" + NSUserName(), "PATH=/usr/bin:/bin", "LC_ALL=C"]
        var pid: pid_t = 0
        let result = try vector([path] + request.arguments) { argv in
            try vector(env) { vars in posix_spawn(&pid, path, &actions, &attrs, argv, vars) }
        }
        guard result == 0, pid > 1 else { throw BarError.failed }
        return pid
    }

    package func perform(_ request: BarRequest) throws -> Data {
        var fds: [Int32] = [-1, -1]
        guard pipe(&fds) == 0 else { throw BarError.failed }
        let source = fds[0]
        defer {
            close(source)
            if fds[1] >= 0 { close(fds[1]) }
        }
        guard source > STDERR_FILENO, fds[1] > STDERR_FILENO,
              fcntl(source, F_SETFL, O_NONBLOCK) == 0 else { throw BarError.failed }
        let deadline = Self.now + 800_000_000
        let pid = try launch(request, output: fds[1])
        close(fds[1])
        fds[1] = -1
        return try Self.collect(pid: pid, source: source, deadline: deadline)
    }

    package static var now: UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) }

    // Only our own direct, unreaped CLI child may be stopped on error.
    // Never send a signal to the bar itself or to any process group.
    package static func collect(pid: pid_t, source: Int32, deadline: UInt64) throws -> Data {
        guard pid > 1, source > STDERR_FILENO else { throw BarError.failed }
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
            guard start < deadline else { throw BarError.timeout }
            let result = poll(&descriptor, 1, Int32((deadline - start + 999_999) / 1_000_000))
            if result < 0 && errno == EINTR { continue }
            if result == 0 { throw BarError.timeout }
            guard result > 0 else { throw BarError.failed }
            let count = read(source, &bytes, bytes.count)
            if count < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            guard count >= 0, count <= Replies.limit - data.count else { throw BarError.invalid }
            if count == 0 { break }
            data.append(contentsOf: bytes.prefix(count))
        }
        while now < deadline {
            let result = waitpid(pid, &status, WNOHANG)
            if result == pid {
                reaped = true
                guard status == 0 else { throw BarError.failed }
                return data
            }
            if result < 0 && errno != EINTR { throw BarError.failed }
            usleep(500)
        }
        throw BarError.timeout
    }
}
