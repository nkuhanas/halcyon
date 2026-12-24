import Darwin
import Foundation

/// What Capture's rolling clip says about itself. Counts and sizes only, plus
/// the one file the owner just asked for.
package struct ClipState: Codable, Equatable, Sendable {
    package struct Saved: Codable, Equatable, Sendable {
        package let request: UInt8
        /// Missing when the save failed.
        package let file: String?
        package init(request: UInt8, file: String?) { (self.request, self.file) = (request, file) }
    }
    /// What the recorder is really doing, whatever was asked for.
    package enum Mic: String, Codable, Sendable { case off, on, unavailable }
    package var paused = false
    package var mic = Mic.off
    package var limit: Int
    package var held = 0
    package var bytes = 0
    package var width = 0, height = 0
    package var saved: Saved?

    package init(limit: Int) { self.limit = limit }

    package static func title(_ state: Self?) -> String {
        guard let state else { return "Clipping is off" }
        if state.paused { return "Clipping is paused" }
        return switch state.mic {
        case .off: "Clipping is on"
        case .on: "Clipping is on, with mic"
        case .unavailable: "Clipping is on, mic unavailable"
        }
    }

    package static func span(_ seconds: Int) -> String {
        seconds < 60 ? "\(seconds) seconds" : seconds == 60 ? "minute" : "\(seconds / 60) minutes"
    }

    package var detail: String {
        if paused { return "Cleared while locked or asleep. Resumes when you return." }
        guard held > 0 else { return "Starting. Keeps the last \(Self.span(limit))." }
        return "\(min(held, limit)) of \(limit) s ready  ·  \(max(1, bytes / 1_000_000)) MB  ·  \(width) × \(height)"
    }
}

/// One private file beside Capture's locks. The recorder's lock decides
/// whether clipping is on, so a crash cannot leave it looking active.
package struct ClipStore: Sendable {
    package static let lock = "clip.lock"
    private let lock, file: URL

    package init(_ folder: URL) {
        lock = folder.appendingPathComponent(Self.lock)
        file = folder.appendingPathComponent("clip.json")
    }

    package static var installed: Self {
        Self(FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Halcyon/Capture", isDirectory: true))
    }

    package func write(_ state: ClipState) throws {
        try JSONEncoder().encode(state).write(to: file, options: .atomic)
        guard chmod(file.path, 0o600) == 0 else { throw CocoaError(.fileWriteNoPermission) }
    }

    package func clear() { unlink(file.path) }

    /// Nil when clipping is off. Asking never takes the lock.
    package func read() -> ClipState? {
        guard held, let data = Self.contents(file) else { return nil }
        return try? JSONDecoder().decode(ClipState.self, from: data)
    }

    private var held: Bool {
        let fd = open(lock.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var probe = flock()
        probe.l_type = Int16(F_WRLCK)
        probe.l_whence = Int16(SEEK_SET)
        return fcntl(fd, F_GETLK, &probe) == 0 && probe.l_type != Int16(F_UNLCK)
    }

    private static func contents(_ url: URL) -> Data? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFREG,
              info.st_mode & 0o077 == 0, (1...4096).contains(info.st_size) else { return nil }
        var bytes = [UInt8](repeating: 0, count: Int(info.st_size))
        guard Darwin.read(fd, &bytes, bytes.count) == bytes.count else { return nil }
        return Data(bytes)
    }
}
