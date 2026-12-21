import AppKit
import DesktopProfile
import Foundation
import OwnerDesktop
import SQLite3

/// A profile route, or any installed app the launcher names by bundle ID.
package enum LaunchTarget: Equatable, Sendable { case route(Destination), bundle(String), terminal(String) }

package struct LaunchSpec: Sendable {
    let bundle: String
    let path: String
    let arguments: [String]
    // The launch is an explicit owner action. A fresh instance and a
    // background launch are separate choices. Ghostty creates its first
    // terminal on applicationDidBecomeActive, including when hosting Yazi.
    package static func configuration(for target: LaunchTarget, arguments: [String]) -> NSWorkspace.OpenConfiguration {
        let config = NSWorkspace.OpenConfiguration()
        config.arguments = arguments
        config.promptsUserIfNeeded = false
        // Another app opens, or reopens if already running. It decides whether that adds a window.
        let app: Destination
        switch target {
        case .route(let route): app = route
        case .terminal: app = .ghostty
        case .bundle: return config
        }
        config.createsNewApplicationInstance = app != .obsidian
        config.activates = app != .firefox
        return config
    }

    init(_ target: LaunchTarget) throws {
        let app: Destination
        switch target {
        case .route(let route): app = route
        case .terminal(let directory):
            let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            guard let settings = ProfileSnapshot.installed?.profile else { throw TrialError.unsupported }
            (bundle, path) = ("com.mitchellh.ghostty", "/Applications/Ghostty.app")
            arguments = try Self.terminalArguments(settings.ghosttyConfig, home: home) + ["--working-directory=" + directory]
            guard Bundle(path: path)?.bundleIdentifier == bundle else { throw TrialError.unsupported }
            return
        case .bundle(let id):
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { throw TrialError.unsupported }
            (bundle, path, arguments) = (id, url.path, [])
            guard Bundle(path: path)?.bundleIdentifier == bundle else { throw TrialError.unsupported }
            return
        }
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        guard let settings = ProfileSnapshot.installed?.profile else { throw TrialError.unsupported }
        switch app {
        case .halcyon:
            guard let tool = DesktopTerminal.halcyon(home: home) else { throw TrialError.unsupported }
            bundle = "com.mitchellh.ghostty"
            path = "/Applications/Ghostty.app"
            arguments = try Self.terminalArguments(settings.ghosttyConfig, home: home) + tool
        case .ghostty, .yazi:
            let base = try Self.terminalArguments(settings.ghosttyConfig, home: home)
            let yazi = DesktopTerminal.yazi
            guard app != .yazi || FileManager.default.isExecutableFile(atPath: yazi) else {
                throw TrialError.unsupported
            }
            bundle = "com.mitchellh.ghostty"
            path = "/Applications/Ghostty.app"
            arguments = app == .yazi
                ? base + DesktopTerminal.browseHome(home: home, host: DesktopTerminal.filesHost(home: home))
                : base
        case .obsidian:
            bundle = "md.obsidian"
            path = "/Applications/Obsidian.app"
            arguments = []
        case .firefox:
            bundle = "org.mozilla.firefox"
            path = "/Applications/Firefox.app"
            guard let name = settings.firefoxProfile else { throw TrialError.unsupported }
            let root = home.appendingPathComponent("Library/Application Support/Firefox")
            let profile = try Self.selected(named: name, root)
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

    package static func terminalArguments(_ choice: DesktopProfile.TerminalConfig, home: URL) throws -> [String] {
        guard let arguments = DesktopTerminal.arguments(choice, home: home) else { throw TrialError.unsupported }
        return arguments
    }

    // No shell or profile contents. Inspect only the browser's selector database.
    package static func selected(named name: String, _ root: URL) throws -> URL {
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
