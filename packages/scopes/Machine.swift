import Foundation

/// A failure the CLI shows as is. Messages name the fix.
package struct ScopeError: Error, Equatable, CustomStringConvertible {
    package let description: String
    package init(_ message: String) { description = message }
}

/// Runs git with these arguments in this folder and returns standard output. Supplied by the caller,
/// so this package never starts programs itself.
package typealias GitRunner = @Sendable (_ arguments: [String], _ directory: URL) throws -> String

/// Where this machine keeps scopes and Halcyon's own scope settings (D57 decision 21).
package struct ScopeMachine: Sendable {
    package let settings: URL
    package let root: URL
    package let extraRoots: [URL]
    package let hostname: String
    /// The owner's own ssh command, when it is not the first `ssh` on the path.
    package let ssh: String?
    /// SSH hosts that run Halcyon too. `hal <machine>` opens theirs.
    package let machines: [String]
    /// The SSH host for a machine whose name differs from it, such as a key-only alias.
    package let hosts: [String: String]
    /// What to press for tmux's prefix, when a key map sends it for another chord.
    package let prefix: String?

    private struct Document: Decodable {
        let version: Int
        let root: String?
        let extraRoots: [String]?
        let ssh: String?
        let machines: [String]?
        let hosts: [String: String]?
        let prefix: String?
    }

    /// `machine.json` is optional. Without it the root is `~/halcyon` on macOS and `/srv/halcyon` on Linux.
    package static func load(home: URL, hostname: String) throws -> Self {
        #if os(macOS)
        let settings = home.appending(path: "Library/Application Support/Halcyon/Agents", directoryHint: .isDirectory)
        let fallback = home.appending(path: "halcyon", directoryHint: .isDirectory)
        #else
        let settings = home.appending(path: ".config/halcyon", directoryHint: .isDirectory)
        let fallback = URL(filePath: "/srv/halcyon", directoryHint: .isDirectory)
        #endif
        let file = settings.appending(path: "machine.json")
        var root = fallback, extra: [URL] = [], ssh: String?, machines: [String] = [], hosts: [String: String] = [:], prefix: String?
        if FileManager.default.fileExists(atPath: file.path) {
            guard let data = try? Data(contentsOf: file),
                  let document = try? JSONDecoder().decode(Document.self, from: data), document.version == 1
            else { throw ScopeError("\(file.path) is not a valid version 1 settings file") }
            func path(_ text: String) throws -> URL {
                let expanded = text.hasPrefix("~/") ? home.path + text.dropFirst(1) : text
                guard expanded.hasPrefix("/") else { throw ScopeError("\(file.path): \(text) is not an absolute path") }
                return URL(filePath: expanded, directoryHint: .isDirectory)
            }
            if let text = document.root { root = try path(text) }
            extra = try (document.extraRoots ?? []).map(path)
            ssh = try document.ssh.map { try path($0).path }
            machines = document.machines ?? []
            hosts = document.hosts ?? [:]
            prefix = document.prefix
            guard prefix.map(chord) != false else { throw ScopeError("\(file.path): prefix is a chord, such as Cmd+Q") }
            // An SSH destination, never an option.
            guard (machines + hosts.values).allSatisfy({ $0.range(of: "^[A-Za-z0-9_][A-Za-z0-9_.:@%-]*$", options: .regularExpression) != nil }) else {
                throw ScopeError("\(file.path): a machine is an SSH host, such as box or me@box")
            }
            guard Set(hosts.keys).isSubset(of: machines) else { throw ScopeError("\(file.path): hosts names a machine not in machines") }
        }
        let name = hostname.split(separator: ".").first.map { $0.lowercased() } ?? ""
        return Self(settings: settings, root: root, extraRoots: extra, hostname: name, ssh: ssh, machines: machines, hosts: hosts, prefix: prefix)
    }

    /// A short chord name. tmux draws it, so nothing its formats could read as more.
    package static func chord(_ text: String) -> Bool {
        text.range(of: "^[A-Za-z0-9+-]{1,24}$", options: .regularExpression) != nil
    }

    /// The short host name, read without a network lookup.
    package static var localHostname: String {
        var buffer = [CChar](repeating: 0, count: 256)
        guard gethostname(&buffer, buffer.count) == 0 else { return "" }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// The machine's own scope. None when the hostname would collide with the `scopes` folder.
    package var machineScope: URL? {
        hostname.isEmpty || hostname == "scopes" || !ScopeName.valid(hostname, limit: 63) ? nil
            : root.appending(path: hostname, directoryHint: .isDirectory)
    }
}

package enum ScopeName {
    /// The folder's name. A worktree directly inside its repository's folder has the repository's: `site/main` is `site`.
    package static func of(_ scope: URL) -> String {
        let parent = scope.deletingLastPathComponent(), dot = scope.appending(path: ".git")
        let worktree = FileManager.default.fileExists(atPath: dot.path) && !ScopeDiscovery.directory(dot)
        return (worktree && ScopeDiscovery.directory(parent.appending(path: ".git")) ? parent : scope).lastPathComponent
    }

    /// Lowercase words of letters and digits joined by single hyphens.
    package static func valid(_ text: String, limit: Int) -> Bool {
        guard (1...limit).contains(text.utf8.count) else { return false }
        return text.split(separator: "-", omittingEmptySubsequences: false).allSatisfy { part in
            !part.isEmpty && part.utf8.allSatisfy { (0x61...0x7A).contains($0) || (0x30...0x39).contains($0) }
        }
    }
}

/// Machine-local binding of scopes to Contexts: `contexts/<id>.json`, one file per Context.
/// Rewrites keep every field this stage does not know, so later stages can add their own.
package enum ScopeRegistry {
    private static func folder(_ machine: ScopeMachine) -> URL {
        machine.settings.appending(path: "contexts", directoryHint: .isDirectory)
    }

    package static func canonical(_ url: URL) -> String { url.standardizedFileURL.resolvingSymlinksInPath().path }

    /// Context ID to the canonical paths of its scopes.
    package static func contexts(_ machine: ScopeMachine) throws -> [String: [String]] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder(machine).path)) ?? []
        var result: [String: [String]] = [:]
        for name in names where name.hasSuffix(".json") {
            let id = String(name.dropLast(5))
            guard ScopeName.valid(id, limit: 32) else { continue }
            result[id] = try document(id, machine).scopes.compactMap { $0["path"] as? String }
        }
        return result
    }

    package static func context(of path: URL, in contexts: [String: [String]]) -> String? {
        let key = canonical(path)
        return contexts.first { $0.value.contains(key) }?.key
    }

    package static func create(_ id: String, _ machine: ScopeMachine) throws {
        guard ScopeName.valid(id, limit: 32) else {
            throw ScopeError("A Context ID is up to 32 lowercase letters, digits and single hyphens")
        }
        guard try contexts(machine)[id] == nil else { throw ScopeError("Context \(id) already exists") }
        try FileManager.default.createDirectory(at: folder(machine), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try write(["version": 1, "scopes": []], id, machine)
    }

    package static func assign(_ path: URL, to id: String, _ machine: ScopeMachine) throws {
        let all = try contexts(machine)
        guard all[id] != nil else { throw ScopeError("No Context \(id). Create it with `halcyon context new \(id)`") }
        if let other = context(of: path, in: all) {
            if other == id { return }
            throw ScopeError("\(path.path) belongs to Context \(other). Run `halcyon scope unassign` first")
        }
        var (top, scopes) = try document(id, machine)
        scopes.append(["path": canonical(path)])
        top["scopes"] = scopes
        try write(top, id, machine)
    }

    @discardableResult
    package static func unassign(_ path: URL, _ machine: ScopeMachine) throws -> String {
        guard let id = context(of: path, in: try contexts(machine)) else {
            throw ScopeError("\(path.path) is not assigned to a Context")
        }
        var (top, scopes) = try document(id, machine)
        let key = canonical(path)
        scopes.removeAll { $0["path"] as? String == key }
        top["scopes"] = scopes
        try write(top, id, machine)
        return id
    }

    /// The whole Context file: scopes, accounts, credential routes and capacity settings. Holds no secrets.
    package static func settings(_ id: String, _ machine: ScopeMachine) throws -> [String: Any] {
        try document(id, machine).top
    }

    /// Changes one top-level setting other than `scopes` and `version`.
    package static func update(_ id: String, _ key: String, _ machine: ScopeMachine, _ change: (Any?) throws -> Any?) throws {
        guard key != "scopes", key != "version" else { throw ScopeError("\(key) is not a setting") }
        var top = try document(id, machine).top
        top[key] = try change(top[key])
        try write(top, id, machine)
    }

    private static func document(_ id: String, _ machine: ScopeMachine) throws
        -> (top: [String: Any], scopes: [[String: Any]]) {
        let file = folder(machine).appending(path: id + ".json")
        guard let data = try? Data(contentsOf: file),
              let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              top["version"] as? Int == 1, let scopes = top["scopes"] as? [[String: Any]]
        else { throw ScopeError("\(file.path) is not a valid version 1 Context file") }
        return (top, scopes)
    }

    private static func write(_ top: [String: Any], _ id: String, _ machine: ScopeMachine) throws {
        let data = try JSONSerialization.data(withJSONObject: top,
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try (data + Data("\n".utf8)).write(to: folder(machine).appending(path: id + ".json"), options: .atomic)
    }
}
