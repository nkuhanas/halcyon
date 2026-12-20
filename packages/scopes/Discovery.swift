import Foundation

package enum DeltaLayout: String, Codable, Sendable {
    /// `deltas/` at the root, as the template makes.
    case root
    /// `docs/deltas/`, kept by older scopes until the owner migrates them.
    case docs
    case none
}

/// What `halcyon scope list` and the launcher show. Read from files alone, without running git.
package struct ScopeSummary: Equatable, Sendable {
    package let path: URL
    package let context: String?
    package let exists: Bool
    package let branch: String?
    package let remote: Bool
    package let layout: DeltaLayout
    package let latestDelta: String?

    package var name: String { path.lastPathComponent }
}

package enum ScopeDiscovery {
    private static var manager: FileManager { .default }

    static func directory(_ url: URL) -> Bool {
        var folder: ObjCBool = false
        return manager.fileExists(atPath: url.path, isDirectory: &folder) && folder.boolValue
    }

    static func layout(_ dir: URL) -> DeltaLayout {
        if directory(dir.appending(path: "deltas")) { return .root }
        return directory(dir.appending(path: "docs/deltas")) ? .docs : .none
    }

    /// A git repository with a SPEC and a delta folder. Other repositories under a root are not scopes.
    package static func isScope(_ dir: URL) -> Bool {
        manager.fileExists(atPath: dir.appending(path: ".git").path)
            && manager.fileExists(atPath: dir.appending(path: "SPEC.md").path) && layout(dir) != .none
    }

    /// Every scope under the machine's roots, plus every registered path, sorted by name.
    package static func scan(_ machine: ScopeMachine, contexts: [String: [String]]) -> [ScopeSummary] {
        var candidates = children(machine.root.appending(path: "scopes", directoryHint: .isDirectory))
        if let own = machine.machineScope { candidates.append(own) }
        for root in machine.extraRoots { candidates += children(root) }
        var seen = Set<String>(), result: [ScopeSummary] = []
        for url in candidates where isScope(url) && seen.insert(ScopeRegistry.canonical(url)).inserted {
            result.append(summary(url, context: ScopeRegistry.context(of: url, in: contexts)))
        }
        for (id, paths) in contexts {
            for path in paths where seen.insert(path).inserted {
                result.append(summary(URL(filePath: path, directoryHint: .isDirectory), context: id))
            }
        }
        return result.sorted { ($0.name, $0.path.path) < ($1.name, $1.path.path) }
    }

    package static func summary(_ dir: URL, context: String?) -> ScopeSummary {
        guard directory(dir) else {
            return ScopeSummary(path: dir, context: context, exists: false, branch: nil, remote: false,
                                layout: .none, latestDelta: nil)
        }
        let git = gitFolders(dir), kind = layout(dir)
        return ScopeSummary(path: dir, context: context, exists: true, branch: git.map(branch), remote: git.map(remote) ?? false,
                            layout: kind, latestDelta: latest(deltas(dir, kind)))
    }

    /// Delta file names, oldest first. Timestamped and numbered names both sort in order.
    /// Timestamped deltas follow kept historical names such as `HAL-DELTA-0036.md`.
    package static func latest(_ names: [String]) -> String? {
        names.last(where: ScopeCheck.validName) ?? names.last
    }

    package static func deltas(_ dir: URL, _ layout: DeltaLayout) -> [String] {
        let folder: URL
        switch layout {
        case .root: folder = dir.appending(path: "deltas")
        case .docs: folder = dir.appending(path: "docs/deltas")
        case .none: return []
        }
        let names = (try? manager.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasSuffix(".md") && $0 != "TEMPLATE.md" && $0 != "README.md" }.sorted()
    }

    private static func children(_ root: URL) -> [URL] {
        let found = (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                      options: [.skipsHiddenFiles])) ?? []
        return Array(found.filter(directory).prefix(4096))
    }

    /// The worktree's own git folder, for HEAD, and the shared one, for config.
    private static func gitFolders(_ dir: URL) -> (own: URL, common: URL)? {
        let dot = dir.appending(path: ".git")
        if directory(dot) { return (dot, dot) }
        guard let text = try? String(contentsOf: dot, encoding: .utf8), text.hasPrefix("gitdir: ") else { return nil }
        let target = text.dropFirst(8).trimmingCharacters(in: .whitespacesAndNewlines)
        let own = target.hasPrefix("/") ? URL(filePath: target, directoryHint: .isDirectory)
            : dir.appending(path: target, directoryHint: .isDirectory)
        guard let common = try? String(contentsOf: own.appending(path: "commondir"), encoding: .utf8) else { return (own, own) }
        let path = common.trimmingCharacters(in: .whitespacesAndNewlines)
        return (own, path.hasPrefix("/") ? URL(filePath: path, directoryHint: .isDirectory)
                    : own.appending(path: path, directoryHint: .isDirectory).standardizedFileURL)
    }

    private static func branch(_ git: (own: URL, common: URL)) -> String {
        let head = (try? String(contentsOf: git.own.appending(path: "HEAD"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if head.hasPrefix("ref: refs/heads/") { return String(head.dropFirst(16)) }
        return head.count >= 7 ? String(head.prefix(7)) : "unknown"
    }

    private static func remote(_ git: (own: URL, common: URL)) -> Bool {
        let config = (try? String(contentsOf: git.common.appending(path: "config"), encoding: .utf8)) ?? ""
        return config.split(separator: "\n").contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("[remote \"") }
    }
}
