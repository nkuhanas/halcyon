import Darwin
import Foundation

/// Private frecency ranking. Holds only keys, counts and last-use times,
/// never titles, query text, clipboard contents, commands or window IDs.
package struct LauncherHistory: Sendable {
    package enum Failure: Error { case unsafe, write }

    private struct Entry: Codable, Sendable { var count: Int; var last: Double }
    private struct Document: Codable { let version: Int; let entries: [String: Entry] }

    private static let limit = 256
    private let file: URL
    private var entries: [String: Entry] = [:]
    private var loaded = false

    package init(file: URL) { self.file = file }

    package static func valid(_ key: String) -> Bool {
        (try? /(app|action):[A-Za-z0-9._-]{1,128}/.wholeMatch(in: key)) != nil
    }

    private static func safe(_ info: stat, directory: Bool) -> Bool {
        info.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG) && info.st_uid == getuid()
            && info.st_mode & 0o077 == 0 && (directory || info.st_nlink == 1)
    }

    private var folder: URL { file.deletingLastPathComponent() }

    /// Missing, unreadable, corrupt or unsafe files all read as empty.
    package mutating func load() {
        loaded = true
        entries = [:]
        var info = stat()
        guard lstat(folder.path, &info) == 0, Self.safe(info, directory: true) else { return }
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return }
        defer { close(fd) }
        guard fstat(fd, &info) == 0, Self.safe(info, directory: false), info.st_size <= 65_536 else { return }
        var data = Data(count: Int(info.st_size))
        let read = data.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
        guard read == data.count, let document = try? JSONDecoder().decode(Document.self, from: data),
              document.version == 1 else { return }
        entries = document.entries.filter { Self.valid($0.key) && $0.value.count > 0 && $0.value.last.isFinite }
        trim(now: Date())
    }

    package func boost(_ key: String, now: Date) -> Double {
        guard Self.valid(key), let entry = entries[key] else { return 0 }
        let days = max(0, now.timeIntervalSince1970 - entry.last) / 86_400
        return min(1_000, 100 * log2(1 + Double(entry.count)) * pow(0.5, days / 7))
    }

    private mutating func trim(now: Date) {
        guard entries.count > Self.limit else { return }
        let kept = entries.keys.sorted { boost($0, now: now) > boost($1, now: now) }.prefix(Self.limit)
        entries = entries.filter { kept.contains($0.key) }
    }

    /// An invalid key is ignored. An unsafe location throws and changes nothing on disk.
    package mutating func record(_ key: String, now: Date) throws {
        guard Self.valid(key) else { return }
        if !loaded { load() }
        var info = stat()
        if lstat(folder.path, &info) != 0 {
            guard errno == ENOENT, mkdir(folder.path, 0o700) == 0, lstat(folder.path, &info) == 0 else { throw Failure.unsafe }
        }
        guard Self.safe(info, directory: true) else { throw Failure.unsafe }
        if lstat(file.path, &info) == 0 {
            guard Self.safe(info, directory: false) else { throw Failure.unsafe }
        } else if errno != ENOENT { throw Failure.unsafe }
        entries[key, default: Entry(count: 0, last: 0)].count += 1
        entries[key]?.last = now.timeIntervalSince1970
        trim(now: now)
        let data = try JSONEncoder().encode(Document(version: 1, entries: entries))
        let temporary = folder.appendingPathComponent(".\(file.lastPathComponent).\(UUID().uuidString)")
        let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Failure.write }
        let written = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        guard written == data.count, fsync(fd) == 0, close(fd) == 0, rename(temporary.path, file.path) == 0 else {
            unlink(temporary.path)
            throw Failure.write
        }
    }
}
