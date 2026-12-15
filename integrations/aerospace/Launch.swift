import CryptoKit
import Darwin
import DesktopCore
import Foundation
import LocalSystem

// Every possible provider invocation is enumerated here. No passthrough or user-supplied path.
package enum Query: String, CaseIterable {
    case version, monitors, spaces, windows, hints
    package var arguments: [String] {
        switch self {
        case .version: return ["--version"]
        case .monitors:
            return [
                "list-monitors", "--json", "--format",
                "%{monitor-id} %{monitor-appkit-nsscreen-screens-id} %{monitor-is-main}",
            ]
        case .spaces:
            return [
                "list-workspaces", "--all", "--json", "--format",
                "%{workspace} %{monitor-id} %{monitor-appkit-nsscreen-screens-id} %{workspace-is-visible} %{workspace-is-focused}",
            ]
        case .windows:
            return [
                "list-windows", "--all", "--json", "--format",
                "%{window-id} %{window-id-native} %{app-pid} %{workspace} %{monitor-id}",
            ]
        case .hints:
            return [
                "subscribe", "focus-changed", "focused-workspace-changed", "focused-monitor-changed",
                "window-detected",
            ]
        }
    }
    var size: Int {
        switch self {
        case .version: 4096
        case .monitors, .hints: 16384
        case .spaces: 1_048_576
        case .windows: 4_194_304
        }
    }
}

// This is a qualification pin, not a search path. Requalify a changed Homebrew artifact.
struct ValidatedTool {
    static let path = "/opt/homebrew/Caskroom/aerospace/0.22.1-Beta/AeroSpace-v0.22.1-Beta/bin/aerospace"
    static let sha256 = "6e3ca3e32f42156e5a47aa18356e77f4023075fa69fe5cc51e6e4b68f2853406"
    private let identity: stat
    init() throws {
        let file = URL(fileURLWithPath: Self.path)
        guard file.resolvingSymlinksInPath().path == Self.path,
            URL(fileURLWithPath: "/opt/homebrew/bin/aerospace").resolvingSymlinksInPath().path == Self.path
        else { throw Reason.absent }
        var st = stat()
        guard lstat(Self.path, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_mode & 0o022 == 0,
            st.st_uid == getuid() || st.st_uid == 0, st.st_size < 16 * 1024 * 1024,
            access(Self.path, X_OK) == 0
        else { throw Reason.incompatible }
        guard let bytes = try? Data(contentsOf: file),
            SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == Self.sha256
        else { throw Reason.incompatible }
        identity = st
    }
    func verify() throws {
        var st = stat()
        guard lstat(Self.path, &st) == 0, st.st_dev == identity.st_dev, st.st_ino == identity.st_ino,
            st.st_size == identity.st_size, st.st_ctimespec.tv_sec == identity.st_ctimespec.tv_sec,
            st.st_ctimespec.tv_nsec == identity.st_ctimespec.tv_nsec,
            URL(fileURLWithPath: "/opt/homebrew/bin/aerospace").resolvingSymlinksInPath().path == Self.path
        else { throw Reason.identityChanged }
    }
}

private func strings<T>(
    _ values: [String], _ body: (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) throws -> T
) throws -> T {
    var storage = values.map { strdup($0) }
    defer { for item in storage { free(item) } }
    guard !storage.contains(where: { $0 == nil }) else { throw Reason.resourceLimit }
    storage.append(nil)
    return try storage.withUnsafeMutableBufferPointer { try body($0.baseAddress!) }
}

// Only a direct, unreaped child can be signalled. A separate process group contains the
// supervisor and its CLI children should the supervisor itself fail unexpectedly.
final class Child {
    let pid: pid_t
    private let group: Bool
    private var status: Int32?
    private init(pid: pid_t, group: Bool) {
        self.pid = pid
        self.group = group
    }
    deinit { stop() }

    static func worker(control: Socket) throws -> Child {
        guard let path = Bundle.main.executableURL?.resolvingSymlinksInPath().path, path.hasPrefix("/") else {
            throw Reason.unavailable
        }
        return try spawn(path, ["--observation-worker"], control.fd, worker: true)
    }
    static func command(_ action: Query, tool: ValidatedTool, output: Socket) throws -> Child {
        try tool.verify()
        // Child stdout uses blocking writes. Only the receiving end is nonblocking.
        guard fcntl(output.fd, F_SETFL, 0) == 0 else { throw Reason.unavailable }
        return try spawn(ValidatedTool.path, action.arguments, output.fd, worker: false)
    }

    private static func spawn(_ path: String, _ arguments: [String], _ io: Int32, worker: Bool) throws
        -> Child
    {
        guard io > 2 else { throw Reason.unavailable }
        var actions: posix_spawn_file_actions_t?
        var attrs: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw Reason.unavailable }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawnattr_init(&attrs) == 0 else { throw Reason.unavailable }
        defer { posix_spawnattr_destroy(&attrs) }
        var mask = sigset_t()
        var defaults = sigset_t()
        sigemptyset(&mask)
        sigemptyset(&defaults)
        for sig in [SIGINT, SIGTERM, SIGHUP, SIGPIPE] { sigaddset(&defaults, sig) }
        var flags = Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF)
        if worker {
            flags |= Int16(POSIX_SPAWN_SETPGROUP)
            guard posix_spawnattr_setpgroup(&attrs, 0) == 0 else { throw Reason.unavailable }
        }
        guard posix_spawnattr_setsigmask(&attrs, &mask) == 0,
            posix_spawnattr_setsigdefault(&attrs, &defaults) == 0,
            posix_spawnattr_setflags(&attrs, flags) == 0,
            posix_spawn_file_actions_adddup2(&actions, io, worker ? STDIN_FILENO : STDOUT_FILENO) == 0,
            posix_spawn_file_actions_addopen(
                &actions, worker ? STDOUT_FILENO : STDIN_FILENO, "/dev/null", worker ? O_WRONLY : O_RDONLY, 0)
                == 0,
            posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0) == 0
        else { throw Reason.unavailable }
        let env = ["PATH=/usr/bin:/bin", "LANG=C", "LC_ALL=C", "HOME=" + NSHomeDirectory()]
        var pid: pid_t = 0
        let code = try strings([path] + arguments) { argv in
            try strings(env) { vars in posix_spawn(&pid, path, &actions, &attrs, argv, vars) }
        }
        guard code == 0, pid > 1 else { throw Reason.unavailable }
        return Child(pid: pid, group: worker)
    }

    // Bound waits even when a provider closes its output without exiting.
    @discardableResult func wait(until deadline: Tick) -> Int32? {
        if let status { return status }
        var result: Int32 = 0
        repeat {
            let out = waitpid(pid, &result, WNOHANG)
            if out == pid {
                status = result
                return result
            }
            if out < 0 && errno != EINTR {
                status = -1
                return -1
            }
            if monotonic() >= deadline { break }
            usleep(1_000)
        } while true
        return nil
    }

    func stop() {
        guard status == nil else { return }
        if group {
            // Do not reap the leader before fencing the group. Only this group can contain
            // the CLI that survived an unexpected supervisor exit.
            _ = kill(-pid, SIGKILL)
        } else {
            if wait(until: monotonic()) != nil { return }
            _ = kill(pid, SIGTERM)
            if wait(until: monotonic() + 25 * ms) != nil { return }
            _ = kill(pid, SIGKILL)
        }
        var result: Int32 = 0
        while waitpid(pid, &result, 0) < 0 && errno == EINTR {}
        status = result
    }
}
