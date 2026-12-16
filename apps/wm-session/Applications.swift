import AppKit
import Foundation
import OwnerDesktop
import SQLite3

package struct LaunchSpec: Sendable {
    let bundle: String
    let path: String
    let arguments: [String]
    // The launch is an explicit owner action. A fresh instance and a
    // background launch are separate choices. Ghostty creates its first
    // terminal on applicationDidBecomeActive, including when hosting Yazi.
    package static func configuration(for app: Destination, arguments: [String]) -> NSWorkspace.OpenConfiguration {
        let config = NSWorkspace.OpenConfiguration()
        config.arguments = arguments
        config.createsNewApplicationInstance = app != .obsidian
        config.activates = app != .firefox
        config.promptsUserIfNeeded = false
        return config
    }

    init(_ app: Destination) throws {
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        switch app {
        case .ghostty, .yazi:
            let file = home.appendingPathComponent(".config/ghostty/config.ghostty").resolvingSymlinksInPath()
            guard FileManager.default.isReadableFile(atPath: file.path) else { throw TrialError.unsupported }
            let base = ["--config-default-files=false", "--config-file=" + file.path]
            let yazi = "/opt/homebrew/bin/yazi"
            guard app != .yazi || FileManager.default.isExecutableFile(atPath: yazi) else {
                throw TrialError.unsupported
            }
            bundle = "com.mitchellh.ghostty"
            path = "/Applications/Ghostty.app"
            arguments = app == .yazi ? base + ["-e", yazi, home.path] : base
        case .obsidian:
            bundle = "md.obsidian"
            path = "/Applications/Obsidian.app"
            arguments = []
        case .firefox:
            bundle = "org.mozilla.firefox"
            path = "/Applications/Firefox.app"
            let config = home.appendingPathComponent(".config/ghostty/config.ghostty").resolvingSymlinksInPath()
                .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("firefox/config.sh")
            let root = home.appendingPathComponent("Library/Application Support/Firefox")
            let profile = try Self.selected(config, root)
            // Browser remoting is scoped to the chosen profile. Never
            // infer a match from a browser title or open a default profile.
            let lock = profile.appendingPathComponent(".parentlock")
            let open = try Self.locked(lock)
            arguments = ["--profile", profile.path] + (open ? ["--new-window", "about:newtab"] : ["--profiles-activate"])
        }
        guard Bundle(path: path)?.bundleIdentifier == bundle else { throw TrialError.unsupported }
    }

    // Inspect the lock without claiming it. Refuse errors other than a
    // missing lock. This path only runs on the explicit browser chord.
    private static func locked(_ file: URL) throws -> Bool {
        let fd = Darwin.open(file.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        if fd < 0 && errno == ENOENT { return false }
        guard fd >= 0 else { throw TrialError.unsupported }
        defer { close(fd) }
        var lock = Darwin.flock()
        lock.l_type = Int16(F_WRLCK)
        lock.l_whence = Int16(SEEK_SET)
        guard fcntl(fd, F_GETLK, &lock) == 0 else { throw TrialError.unsupported }
        return lock.l_type != F_UNLCK
    }

    // Parse a literal default only. Do not run a shell or read any
    // profile contents. The only database opened is the profile selector.
    package static func selected(_ config: URL, _ root: URL) throws -> URL {
        guard let text = try? String(contentsOf: config, encoding: .utf8), text.utf8.count <= 8_192 else {
            throw TrialError.unsupported
        }
        let prefix = "firefox_default_profile_name="
        let rows = text.split(separator: "\n").filter { $0.hasPrefix(prefix) }
        guard rows.count == 1 else { throw TrialError.unsupported }
        var name = String(rows[0].dropFirst(prefix.count))
        if name.count > 1, name.first == name.last, name.first == "\"" || name.first == "'" {
            name = String(name.dropFirst().dropLast())
        }
        guard !name.isEmpty, name.count <= 128,
              name.allSatisfy({ $0.isLetter || $0.isNumber || " ._-".contains($0) }) else {
            throw TrialError.unsupported
        }
        let directory = root.appendingPathComponent("Profile Groups")
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "sqlite" }
        guard files.count <= 16 else { throw TrialError.unsupported }
        var found: [URL] = []
        for file in files {
            var metadata = stat()
            guard file.resolvingSymlinksInPath().path ==
                    directory.resolvingSymlinksInPath().appendingPathComponent(file.lastPathComponent).path,
                  lstat(file.path, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG,
                  metadata.st_uid == getuid(), metadata.st_size <= 16 * 1_024 * 1_024
            else { throw TrialError.unsupported }
            var db: OpaquePointer?, query: OpaquePointer?
            defer { sqlite3_finalize(query); sqlite3_close(db) }
            guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK,
                  sqlite3_prepare_v2(db, "SELECT path, name FROM Profiles LIMIT 257", -1, &query, nil) == SQLITE_OK
            else { throw TrialError.unsupported }
            var count = 0
            while true {
                let code = sqlite3_step(query)
                if code == SQLITE_DONE { break }
                count += 1
                guard code == SQLITE_ROW, count <= 256, let title = sqlite3_column_text(query, 1),
                      let path = sqlite3_column_text(query, 0) else { throw TrialError.unsupported }
                guard String(cString: title) == name else { continue }
                let value = String(cString: path)
                let candidate = value.hasPrefix("/") ? URL(fileURLWithPath: value) : root.appendingPathComponent(value)
                let actual = candidate.resolvingSymlinksInPath()
                var s = stat()
                guard actual.path.hasPrefix(root.resolvingSymlinksInPath().path + "/"),
                      actual.path == candidate.standardizedFileURL.path, lstat(actual.path, &s) == 0,
                      s.st_mode & S_IFMT == S_IFDIR, s.st_uid == getuid() else { throw TrialError.unsupported }
                found.append(actual)
            }
        }
        guard found.count == 1 else { throw TrialError.unsupported }
        return found[0]
    }
}
