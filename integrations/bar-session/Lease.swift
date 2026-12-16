import Darwin
import Foundation

package enum SessionError: String, Error, CustomStringConvertible {
    case busy = "Another instance owns the bar. Check tools/bar.sh status."
    case storage = "Cannot validate the temporary bar session."
    case incompatible = "Check the installed controls and stop any earlier trial with its original tool."
    case notReady = "The native panels did not become ready."
    case failed = "The native handoff did not complete. Check tools/bar.sh status."
    case recovery = "A previous session has not retired. Run tools/bar.sh stop to retry."
    case timeout = "Timed out waiting for the bar. Check tools/bar.sh status."
    case transport = "The private panel connection closed."
    case stopped = "Session stopped."
    package var description: String { rawValue }
}

// Aggregate evidence only. No window lists, workspace selections, titles,
// addresses, device identifiers or keyboard input go into the session files.
package struct Health: Codable, Equatable, Sendable {
    package var panels = 0
    package var confirmed = 0
    package var banks = 0
    package var freshCounts = 0
    package var unavailable: [String] = []
    package var ownsFocus = false
    package var commits: UInt64 = 0
    package var worstCommitUS: UInt64 = 0
    package var p95CommitUS: UInt64?
    package var p95DrawUS: UInt64?
    package var draws: UInt64 = 0
    package var worstDrawUS: UInt64 = 0
    package var updates: UInt64 = 0
    package var processCPUUS: UInt64 = 0
    package var footprintBytes: UInt64 = 0
    package var rssBytes: UInt64 = 0
    package var idleWakeups: UInt64 = 0
    package var interruptWakeups: UInt64 = 0
    package var childCPUUS: UInt64 = 0
    package var controlFailures: Int = 0
    package var sleeping = false
    package var displayGuard: String?
    package var profileRevision: String?
    package var policyChecks: UInt64?
    package var repairAttempts: UInt64?
    package var workspaceSamples: UInt64?
    package var memorySamples: UInt64?
    package var activityFeed: String?
    package var activityBatches: UInt64?
    package var alertsMuted: Bool?
    package var theme: String?
    package var nativeWM: Bool?

    package init() {}
}

package struct Lease: Codable, Equatable, Sendable {
    package enum Phase: String, Codable, Sendable { case preparing, switching, active, restoring }
    package enum Mode: String, Codable, Sendable { case login, manual }
    // A missing mode identifies a legacy handoff. Never erase its recovery record.
    package let mode: Mode?
    package let id: UUID
    package let start: UInt64
    package let end: UInt64?
    package var checked: UInt64
    package var phase: Phase = .preparing
    package var health: Health?
    package var supervisorCPUUS: UInt64 = 0
    package var supervisorBytes: UInt64 = 0
    package var supervisorChildCPUUS: UInt64 = 0
    package var supervisorInterruptWakeups: UInt64 = 0

    package init(id: UUID, minutes: Int, now: UInt64, mode: Mode = .manual) {
        self.mode = mode
        self.id = id
        self.start = now
        checked = now
        end = (1...1440).contains(minutes) ? now + UInt64(minutes) * 60_000_000_000 : nil
    }

    package func expired(_ now: UInt64) -> Bool { now < start || end.map { now >= $0 } == true }
}

// A fixed, private, per-login temporary directory. Only the supervisor holding
// the advisory lock may create or erase a recovery record. Stop requests are
// scoped to its UUID. No process is located or killed using an on-disk PID.
package final class SessionFiles {
    private let directory: Int32
    private let descriptor: Int32
    private var locked = false

    package static func local() throws -> SessionFiles {
        var bytes = [CChar](repeating: 0, count: Int(PATH_MAX))
        let n = confstr(_CS_DARWIN_USER_TEMP_DIR, &bytes, bytes.count)
        guard (2...bytes.count).contains(n) else { throw SessionError.storage }
        let root = String(decoding: bytes.prefix(n - 1).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return try SessionFiles(under: root)
    }

    private static func privateNode(_ fd: Int32, directory: Bool) -> Bool {
        var st = stat()
        return fd >= 0 && fstat(fd, &st) == 0 && st.st_uid == getuid()
            && st.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG)
            && st.st_mode & 0o077 == 0 && (directory || st.st_nlink == 1)
    }

    package init(under root: String) throws {
        let dirFlags = O_CLOEXEC | O_RDONLY | O_NOFOLLOW | O_DIRECTORY
        let base = open(root, dirFlags)
        guard base >= 0 else { throw SessionError.storage }
        defer { close(base) }
        let name = "halcyon-rail-v1"
        guard Self.privateNode(base, directory: true),
              mkdirat(base, name, 0o700) == 0 || errno == EEXIST else { throw SessionError.storage }
        let dir = openat(base, name, dirFlags)
        guard Self.privateNode(dir, directory: true) else {
            if dir >= 0 { close(dir) }
            throw SessionError.storage
        }
        let file = openat(dir, "owner", O_CLOEXEC | O_NOFOLLOW | O_CREAT | O_RDWR | O_NONBLOCK, 0o600)
        guard Self.privateNode(file, directory: false) else {
            if file >= 0 { close(file) }
            close(dir)
            throw SessionError.storage
        }
        directory = dir
        descriptor = file
    }
    deinit { close(descriptor); close(directory) }

    package func claim() throws {
        guard !locked else { throw SessionError.busy }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            throw errno == EWOULDBLOCK ? SessionError.busy : SessionError.storage
        }
        locked = true
    }

    private func read<T: Decodable>(_ type: T.Type, from name: String) throws -> T? {
        let fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        if fd < 0 && errno == ENOENT { return nil }
        guard fd >= 0 else { throw SessionError.storage }
        defer { close(fd) }
        guard Self.privateNode(fd, directory: false) else { throw SessionError.storage }
        var data = [UInt8](repeating: 0, count: 4097)
        let n = Darwin.read(fd, &data, data.count)
        guard (1...4096).contains(n),
              let decoded = try? JSONDecoder().decode(T.self, from: Data(data.prefix(n))) else { throw SessionError.storage }
        return decoded
    }

    private func replace<T: Encodable>(_ item: T, at name: String) throws {
        let data = try JSONEncoder().encode(item)
        guard (1...4096).contains(data.count) else { throw SessionError.storage }
        let tmp = UUID().uuidString
        let fd = openat(directory, tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw SessionError.storage }
        defer { close(fd); unlinkat(directory, tmp, 0) }
        guard data.withUnsafeBytes({ Darwin.write(fd, $0.baseAddress!, data.count) }) == data.count,
              renameat(directory, tmp, directory, name) == 0 else { throw SessionError.storage }
    }

    package func lease() throws -> Lease? { try read(Lease.self, from: "session") }
    package func publish(_ lease: Lease) throws {
        guard locked else { throw SessionError.busy }
        try replace(lease, at: "session")
    }
    package func clear(_ id: UUID) throws {
        guard locked, try lease()?.id == id else { throw SessionError.busy }
        guard unlinkat(directory, "session", 0) == 0 else { throw SessionError.storage }
        unlinkat(directory, "stop", 0)
    }
    package func requestStop(_ id: UUID) throws {
        guard try lease()?.id == id else { return }
        try replace(id, at: "stop")
    }
    package func stopping(_ id: UUID) throws -> Bool { try read(UUID.self, from: "stop") == id }
}
