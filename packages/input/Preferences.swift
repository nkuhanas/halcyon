import Darwin
import DesktopProfile
import Foundation

/// Persist only a local preference for an exact profile rule. Editing the
/// underlying profile changes its defaults and invalidates an older override.
package struct PointerPreferences: Sendable, Equatable {
    package let profile: String
    package let defaults: [PointerRule]
    package private(set) var values: [PointerTuning]
    package fileprivate(set) var revision: String

    package init(profile: String, rules: [PointerRule]) throws {
        guard PointerRule.valid(rules) else { throw PointerFailure.invalid }
        self.profile = profile
        self.defaults = rules
        self.values = rules.map(\.tuning)
        self.revision = ""
    }

    package mutating func edit(_ index: Int, _ tuning: PointerTuning) throws {
        guard defaults.indices.contains(index), tuning.valid(for: defaults[index].device) else {
            throw PointerFailure.invalid
        }
        values[index] = tuning
    }
}

package enum PointerFailure: Error { case invalid, storage, conflict, busy }

/// The runtime never reads from a repository at login. Atomic publication,
/// a short writer lease and a content check keep a stale editor from winning.
package struct PointerStore: Sendable {
    package let folder: URL
    package static let installed = Self(folder: FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Halcyon/Input"))

    private struct Image: Codable {
        struct Change: Codable {
            let base: PointerRule
            let value: PointerTuning
        }
        let version: Int
        let profile: String
        let edits: [Change]
    }

    package init(folder: URL) { self.folder = folder }

    func file(_ id: String) throws -> URL {
        guard id.range(of: "^[a-z][a-z0-9-]{0,47}$", options: .regularExpression) != nil,
              id.last?.isNewline != true else { throw PointerFailure.invalid }
        return folder.appendingPathComponent("preferences-" + id + ".json")
    }

    package func read(_ profile: String, defaults: [PointerRule]) throws -> PointerPreferences {
        var result = try PointerPreferences(profile: profile, rules: defaults)
        guard let data = try bytes(file(profile)) else { return result }
        let image = try JSONDecoder().decode(Image.self, from: data)
        guard image.version == 1, image.profile == profile, PointerRule.valid(image.edits.map(\.base)),
              image.edits.allSatisfy({ $0.value.valid(for: $0.base.device) }),
              try JSONSerialization.jsonObject(with: data) as? NSDictionary
                == JSONSerialization.jsonObject(with: JSONEncoder().encode(image)) as? NSDictionary
        else { throw PointerFailure.invalid }
        for change in image.edits {
            if let i = defaults.firstIndex(of: change.base) { try result.edit(i, change.value) }
        }
        result.revision = ProfileSnapshot.digest(data)
        return result
    }

    package func save(_ draft: PointerPreferences) throws -> PointerPreferences {
        let lease = try lock("preferences.lock")
        defer { close(lease) }
        let current = try read(draft.profile, defaults: draft.defaults)
        guard current.revision == draft.revision else { throw PointerFailure.conflict }
        let changes = zip(draft.defaults, draft.values).compactMap { rule, value in
            rule.tuning == value ? nil : Image.Change(base: rule, value: value)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let image = Image(version: 1, profile: draft.profile, edits: changes)
        try write(encoder.encode(image), to: file(draft.profile))
        let saved = try read(draft.profile, defaults: draft.defaults)
        guard saved.values == draft.values else { throw PointerFailure.conflict }
        return saved
    }

    private func validate() throws {
        var st = stat()
        guard folder.resolvingSymlinksInPath().path == folder.path,
              lstat(folder.path, &st) == 0, st.st_uid == getuid(),
              st.st_mode & S_IFMT == S_IFDIR, st.st_mode & 0o077 == 0 else { throw PointerFailure.storage }
    }

    private func safe(_ fd: Int32, limit: Int = 32_768) throws -> Int {
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_uid == getuid(), st.st_nlink == 1,
              st.st_mode & S_IFMT == S_IFREG, st.st_mode & 0o7777 == 0o600,
              (0...limit).contains(Int(st.st_size)) else { throw PointerFailure.storage }
        return Int(st.st_size)
    }

    func bytes(_ file: URL, limit: Int = 32_768) throws -> Data? {
        try validate()
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if fd < 0, errno == ENOENT { return nil }
        guard fd >= 0 else { throw PointerFailure.storage }
        defer { close(fd) }
        let size = try safe(fd, limit: limit)
        var data = Data(count: size)
        guard size > 0, data.withUnsafeMutableBytes({ Darwin.read(fd, $0.baseAddress, size) }) == size
        else { throw PointerFailure.storage }
        return data
    }

    func write(_ data: Data, to url: URL, limit: Int = 32_768) throws {
        try validate()
        guard (1...limit).contains(data.count) else { throw PointerFailure.invalid }
        let tmp = folder.appendingPathComponent("." + UUID().uuidString)
        let fd = open(tmp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw PointerFailure.storage }
        defer { close(fd); unlink(tmp.path) }
        guard data.withUnsafeBytes({ Darwin.write(fd, $0.baseAddress, data.count) }) == data.count,
              rename(tmp.path, url.path) == 0 else { throw PointerFailure.storage }
    }

    func lock(_ name: String) throws -> Int32 {
        try validate()
        let fd = open(folder.appendingPathComponent(name).path, O_CREAT | O_RDWR | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw PointerFailure.storage }
        do {
            _ = try safe(fd)
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw PointerFailure.busy }
            return fd
        } catch {
            close(fd)
            throw error
        }
    }

    package func claim() throws -> Int32 { try lock("writer.lock") }

    package func publish(_ state: PointerStatus) throws {
        try write(JSONEncoder().encode(state), to: folder.appendingPathComponent("status.json"))
    }

    package func status() -> PointerStatus? {
        guard let data = try? bytes(folder.appendingPathComponent("status.json")),
              let status = try? JSONDecoder().decode(PointerStatus.self, from: data),
              status.pid > 1, status.states.count <= 16, status.birth != 0,
              PointerStatus.birth(of: status.pid) == status.birth else { return nil }
        return status
    }
}
