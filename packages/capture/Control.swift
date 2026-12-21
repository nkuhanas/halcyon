import Darwin
import Foundation

/// Short-lived apps hold a shared release lock. The installer takes it exclusively.
/// File descriptors are never inherited and no process is addressed by PID.
package final class CaptureLock: Sendable {
    let fd: Int32
    private init(fd: Int32) { self.fd = fd }
    deinit { close(fd) }

    static func file(_ name: String, in directory: URL, limit: Int = 1) throws -> CaptureLock {
        let file = directory.appendingPathComponent(name)
        let fd = open(file.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw CaptureIssue.storage }
        let lock = CaptureLock(fd: fd)
        var s = stat()
        guard fstat(fd, &s) == 0, (s.st_mode & S_IFMT) == S_IFREG, s.st_uid == getuid(),
              s.st_mode & 0o077 == 0, s.st_nlink == 1, s.st_size <= limit else { throw CaptureIssue.storage }
        return lock
    }

    func acquire(_ kind: Int32) -> Bool {
        flock(fd, kind | LOCK_NB) == 0
    }

    static func entry(in directory: URL) throws -> CaptureLock {
        let mutex = try file("entry.lock", in: directory)
        var tries = 0
        while !mutex.acquire(LOCK_EX) {
            guard errno == EWOULDBLOCK, tries < 40 else { throw CaptureIssue.busy }
            tries += 1
            usleep(500)
        }
        return mutex
    }

    // An unanswered permission prompt or launcher is one presentation even
    // when a shortcut is pressed repeatedly. Do not hold a recording lease.
    package static func panel(in directory: URL) throws -> CaptureLock {
        let lock = try file("panel.lock", in: directory)
        guard lock.acquire(LOCK_EX) else { throw CaptureIssue.busy }
        return lock
    }

    package static func running(in directory: URL) throws -> CaptureLock {
        var s = stat()
        guard lstat(directory.path, &s) == 0, (s.st_mode & S_IFMT) == S_IFDIR,
              s.st_uid == getuid(), s.st_mode & 0o077 == 0 else { throw CaptureIssue.storage }
        let lock = try file("release.lock", in: directory)
        guard lock.acquire(LOCK_SH) else { throw CaptureIssue.busy }
        return lock
    }
}

/// Two invocations can communicate only a stop. A stale byte can never start
/// a capture. The lock dies with the capturing process. Initialization and
/// stop requests use a short separate lock so a late stop cannot cross epochs.
@MainActor
package final class CaptureGate {
    package enum Admission { case acquired(CaptureGate), stopSent, busy, idle }
    private static let still: UInt8 = 1, movie: UInt8 = 2, stop: UInt8 = 3
    private let lease: CaptureLock
    private var source: (any DispatchSourceFileSystemObject)?
    private var requested = false

    private init(_ lease: CaptureLock) { self.lease = lease }

    package static func enter(_ kind: CaptureKind?, in directory: URL) throws -> Admission {
        let mutex = try CaptureLock.entry(in: directory)
        defer { withExtendedLifetime(mutex) {} }
        let file = try CaptureLock.file("active.lock", in: directory)
        if file.acquire(LOCK_EX) {
            guard let kind else { return .idle }
            var value = kind.records ? movie : still
            guard pwrite(file.fd, &value, 1, 0) == 1 else { throw CaptureIssue.storage }
            return .acquired(CaptureGate(file))
        }
        guard errno == EWOULDBLOCK else { throw CaptureIssue.storage }
        var byte: UInt8 = 0
        guard kind?.records != false, pread(file.fd, &byte, 1, 0) == 1,
              byte == movie || byte == stop else { return .busy }
        byte = stop
        guard pwrite(file.fd, &byte, 1, 0) == 1 else { throw CaptureIssue.storage }
        return .stopSent
    }

    package func watch(_ action: @escaping @MainActor () -> Void) {
        precondition(source == nil)
        let monitor = DispatchSource.makeFileSystemObjectSource(fileDescriptor: lease.fd,
                                                                 eventMask: .write, queue: .main)
        source = monitor
        let observe: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self, self.source != nil, !self.requested else { return }
            var byte: UInt8 = 0
            if pread(self.lease.fd, &byte, 1, 0) != 1 || byte == Self.stop {
                self.requested = true
                action()
            }
        }
        // A stop may precede registration. File contents are authoritative.
        monitor.setRegistrationHandler { MainActor.assumeIsolated { observe() } }
        monitor.setEventHandler { MainActor.assumeIsolated { observe() } }
        monitor.setCancelHandler { [lease] in withExtendedLifetime(lease) {} }
        monitor.activate()
    }

    package func close() {
        source?.cancel()
        source = nil
        // The launch stack and Dispatch cancellation may both retain the
        // descriptor while the save card is visible. Release ownership now.
        flock(lease.fd, LOCK_UN)
    }
}

/// Held for as long as clipping is on. Another invocation can only end it or
/// ask for a save. Two bytes, a stop and a count of saves, so neither request
/// can overwrite the other.
@MainActor
package final class ClipGate {
    private let lease: CaptureLock
    private var source: (any DispatchSourceFileSystemObject)?
    private var seen: UInt8 = 0

    private init(_ lease: CaptureLock) { self.lease = lease }

    /// Nil when clipping was on and has been asked to stop.
    package static func toggle(_ name: String, in directory: URL) throws -> ClipGate? {
        let mutex = try CaptureLock.entry(in: directory)
        defer { withExtendedLifetime(mutex) {} }
        let file = try CaptureLock.file(name, in: directory, limit: 2)
        var bytes: [UInt8] = [0, 0]
        if file.acquire(LOCK_EX) {
            guard pwrite(file.fd, &bytes, 2, 0) == 2 else { throw CaptureIssue.storage }
            return ClipGate(file)
        }
        guard errno == EWOULDBLOCK else { throw CaptureIssue.storage }
        bytes[0] = 1
        guard pwrite(file.fd, &bytes, 1, 0) == 1 else { throw CaptureIssue.storage }
        return nil
    }

    /// The number of this request, or nil when clipping is off.
    package static func save(_ name: String, in directory: URL) throws -> UInt8? {
        let mutex = try CaptureLock.entry(in: directory)
        defer { withExtendedLifetime(mutex) {} }
        let file = try CaptureLock.file(name, in: directory, limit: 2)
        if file.acquire(LOCK_EX) { return nil }
        var count: UInt8 = 0
        guard errno == EWOULDBLOCK, pread(file.fd, &count, 1, 1) == 1 else { throw CaptureIssue.storage }
        count &+= 1
        guard pwrite(file.fd, &count, 1, 1) == 1 else { throw CaptureIssue.storage }
        return count
    }

    package func watch(save: @escaping @MainActor (UInt8) -> Void, stop: @escaping @MainActor () -> Void) {
        precondition(source == nil)
        let monitor = DispatchSource.makeFileSystemObjectSource(fileDescriptor: lease.fd, eventMask: .write, queue: .main)
        source = monitor
        let observe: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self, self.source != nil else { return }
            var bytes: [UInt8] = [0, 0]
            guard pread(self.lease.fd, &bytes, 2, 0) == 2, bytes[0] == 0 else {
                // The owner still holds the lock until its last save is done.
                self.source?.cancel()
                self.source = nil
                stop()
                return
            }
            if bytes[1] != self.seen { self.seen = bytes[1]; save(bytes[1]) }
        }
        // A request may precede registration. File contents are authoritative.
        monitor.setRegistrationHandler { MainActor.assumeIsolated { observe() } }
        monitor.setEventHandler { MainActor.assumeIsolated { observe() } }
        monitor.setCancelHandler { [lease] in withExtendedLifetime(lease) {} }
        monitor.activate()
    }

    package func close() {
        source?.cancel()
        source = nil
        flock(lease.fd, LOCK_UN)
    }
}
