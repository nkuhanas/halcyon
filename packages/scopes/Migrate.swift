import Foundation

/// Adopts the scope layout in an existing repository, and moves it into `<root>/scopes/<slug>` (D57).
/// `inPlace` leaves the folder where it is, for a repository that services or many worktrees reach by path.
/// Old deltas keep their contents; only their names, folder and the links that point at them change.
/// Nothing the owner has staged or left uncommitted is committed.
package enum ScopeMigration {
    package struct Result: Sendable {
        package let path: URL
        package let renamed: [String: String]
        package let added: [String]
        package let skipped: [String]
    }

    package static func migrate(_ source: URL, slug: String, context: String, keepNames: Bool, inPlace: Bool = false, decision: String?,
                                machine: ScopeMachine, now: Date, git: GitRunner, home: String? = nil) throws -> Result {
        let manager = FileManager.default
        guard ScopeName.valid(slug, limit: 64) else {
            throw ScopeError("A scope name is up to 64 lowercase letters, digits and single hyphens")
        }
        guard ScopeDiscovery.directory(source.appending(path: ".git")) else {
            throw ScopeError("\(source.path) is not the main folder of a git repository")
        }
        guard try ScopeRegistry.contexts(machine)[context] != nil else {
            throw ScopeError("No Context \(context). Create it with `halcyon context new \(context)`")
        }
        let parent = machine.root.appending(path: "scopes", directoryHint: .isDirectory)
        let target = inPlace ? source : parent.appending(path: slug, directoryHint: .isDirectory)
        guard inPlace || !manager.fileExists(atPath: target.path) else { throw ScopeError("\(target.path) already exists") }
        guard (try? git(["diff", "--cached", "--quiet"], source)) != nil else {
            throw ScopeError("\(source.path) has staged changes. Commit or unstage them first")
        }
        let base = try git(["rev-parse", "HEAD"], source).trimmingCharacters(in: .whitespacesAndNewlines)
        let tracked = Set(try git(["ls-files", "-z"], source).split(separator: "\0").map(String.init))
        let dirty = Set(try git(["status", "--porcelain", "-z", "--untracked-files=no"], source)
            .split(separator: "\0").map { String($0.dropFirst(3)) })

        // 1. Plan where every delta goes: old path to new path, relative to the repository.
        var moves: [String: String] = [:]
        let layout = ScopeDiscovery.layout(source)
        if layout == .docs, manager.fileExists(atPath: source.appending(path: "deltas").path) {
            throw ScopeError("\(source.path) has both docs/deltas/ and deltas/. Merge them first")
        }
        let folder = layout == .docs ? "docs/deltas/" : "deltas/"
        var skipped: [String] = []
        var used = Set<String>()
        for name in ScopeDiscovery.deltas(source, layout) + ["TEMPLATE.md", "README.md"] {
            let old = folder + name
            guard tracked.contains(old) else {
                if manager.fileExists(atPath: source.appending(path: old).path), name.hasSuffix(".md"),
                   name != "TEMPLATE.md", name != "README.md" {
                    skipped.append(old + " (not committed, left as is)")
                }
                continue
            }
            var new = name
            if !keepNames, name != "TEMPLATE.md", name != "README.md", !ScopeCheck.validName(name) {
                let added = try git(["log", "--diff-filter=A", "--follow", "--format=%ct", "--", old], source)
                    .split(separator: "\n").last.flatMap { TimeInterval($0) }
                let stem = slugify(String(name.dropLast(3)))
                new = "\(ScopeTemplates.stamp(Date(timeIntervalSince1970: added ?? now.timeIntervalSince1970)))-\(stem).md"
                var count = 2
                while used.contains(new) { new = "\(new.dropLast(3))-\(count).md"; count += 1 }
            }
            used.insert(new)
            if folder + name != "deltas/" + new { moves[old] = "deltas/" + new }
        }
        if let busy = moves.keys.first(where: dirty.contains) {
            throw ScopeError("\(busy) has uncommitted changes. Commit or discard them first")
        }

        // 2. Move the files, then point every markdown link at the new places.
        if layout == .docs {
            try manager.createDirectory(at: source.appending(path: "deltas"), withIntermediateDirectories: true)
        }
        for (old, new) in moves.sorted(by: { $0.key < $1.key }) { _ = try git(["mv", "--", old, new], source) }
        if layout == .docs, let rest = try? manager.contentsOfDirectory(atPath: source.appending(path: "docs/deltas").path),
           rest.isEmpty {
            try? manager.removeItem(at: source.appending(path: "docs/deltas"))
        }
        var staged: [String] = []
        for file in tracked where file.hasSuffix(".md") {
            let now = moves[file] ?? file
            guard let text = try? String(contentsOf: source.appending(path: now), encoding: .utf8) else { continue }
            let updated = relink(text, file: file, moved: now, moves: moves)
            guard updated != text else { continue }
            if dirty.contains(file) { skipped.append(file + " (uncommitted changes, links not updated)"); continue }
            try Data(updated.utf8).write(to: source.appending(path: now))
            staged.append(now)
        }
        for file in ["AGENTS.md", "CONTRIBUTING.md"] where tracked.contains(file) && !dirty.contains(file) {
            let url = source.appending(path: file)
            if let text = try? String(contentsOf: url, encoding: .utf8), text.contains("docs/deltas") {
                try Data(text.replacingOccurrences(of: "docs/deltas", with: "deltas").utf8).write(to: url)
                staged.append(file)
            }
        }

        // 3. Add what the layout needs, and the adoption delta.
        var added: [String] = []
        try manager.createDirectory(at: source.appending(path: "deltas"), withIntermediateDirectories: true)
        let templates = [("SPEC.md", ScopeTemplates.spec(slug: slug, date: String(ScopeTemplates.stamp(now).prefix(10)))),
                         ("AGENTS.md", ScopeTemplates.agents), ("CONTRIBUTING.md", ScopeTemplates.contributing),
                         ("deltas/TEMPLATE.md", ScopeTemplates.delta)]
        for (name, text) in templates where !manager.fileExists(atPath: source.appending(path: name).path) {
            try Data(text.utf8).write(to: source.appending(path: name), options: .withoutOverwriting)
            added.append(name)
        }
        let record = "deltas/\(ScopeTemplates.stamp(now))-adopt-scope.md"
        // The record is committed, so it names folders from the home, never the owner's account path.
        let shown = { (url: URL) in home.map { url.path.hasPrefix($0 + "/") ? "~" + url.path.dropFirst($0.count) : url.path } ?? url.path }
        try Data(adoption(slug: slug, from: shown(source), to: shown(target), base: base, decision: decision, moves: moves,
                          added: added).utf8).write(to: source.appending(path: record), options: .withoutOverwriting)
        _ = try git(["add", "--"] + Array(Set(staged + added + [record])).sorted(), source)
        _ = try git(["commit", "-q", "-m", "docs: adopt the Halcyon scope layout"], source)

        let result = Result(path: target, renamed: moves, added: added + [record], skipped: skipped)
        if inPlace {
            try ScopeRegistry.assign(target, to: context, machine)
            return result
        }

        // 4. Move the folder, reconnect its worktrees and record its Context.
        // Git records real paths (/private/var); compare canonical forms.
        let home = ScopeRegistry.canonical(source)
        let worktrees = linkedWorktrees(source).map { ScopeRegistry.canonical(URL(filePath: $0)) }
        try manager.createDirectory(at: parent, withIntermediateDirectories: true)
        try manager.moveItem(at: source, to: target)
        let paths = worktrees.map { path -> String in
            path.hasPrefix(home + "/") ? target.path + path.dropFirst(home.count) : path
        }.filter { manager.fileExists(atPath: $0) }
        _ = try? git(["worktree", "repair"] + paths, target)
        try ScopeRegistry.assign(target, to: context, machine)
        return result
    }

    /// Lowercase words from an old delta name, without the dates and time zones some names carried.
    package static func slugify(_ name: String) -> String {
        var words = name.lowercased().split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) }).map(String.init)
        var index = 0
        while index < words.count {
            func digits(_ i: Int, _ n: Int) -> Bool { i < words.count && words[i].count == n && words[i].allSatisfy(\.isNumber) }
            if digits(index, 4), digits(index + 1, 2), digits(index + 2, 2) {
                var end = index + 3
                if digits(end, 2), digits(end + 1, 2), digits(end + 2, 2) { end += 3 }
                if end < words.count, ["est", "edt", "pst", "pdt", "cst", "cdt", "utc", "z"].contains(words[end]) { end += 1 }
                words.removeSubrange(index..<end)
            } else {
                index += 1
            }
        }
        let slug = words.joined(separator: "-")
        return slug.isEmpty ? "delta" : String(slug.prefix(80))
    }

    /// Rewrites relative markdown links whose target moved, or whose own file moved.
    package static func relink(_ text: String, file: String, moved: String, moves: [String: String]) -> String {
        guard !moves.isEmpty else { return text }
        var out = "", rest = Substring(text)
        while let open = rest.range(of: "](") {
            out += rest[..<open.upperBound]
            rest = rest[open.upperBound...]
            guard let close = rest.firstIndex(where: { $0 == ")" || $0 == " " || $0 == "\n" }) else { break }
            let link = String(rest[..<close])
            rest = rest[close...]
            out += rewrite(link, file: file, moved: moved, moves: moves) ?? link
        }
        return out + rest
    }

    private static func rewrite(_ link: String, file: String, moved: String, moves: [String: String]) -> String? {
        if link.isEmpty || link.hasPrefix("#") || link.hasPrefix("/") || link.contains("://") || link.hasPrefix("mailto:") {
            return nil
        }
        let parts = link.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let path = String(parts[0]), fragment = parts.count > 1 ? "#" + parts[1] : ""
        let target = normalize(directory(of: file) + path)
        let newTarget = moves[target] ?? target
        guard newTarget != target || moved != file else { return nil }
        return relative(from: directory(of: moved), to: newTarget) + fragment
    }

    private static func directory(of file: String) -> String {
        guard let slash = file.lastIndex(of: "/") else { return "" }
        return String(file[...slash])
    }

    private static func normalize(_ path: String) -> String {
        var parts: [Substring] = []
        for part in path.split(separator: "/", omittingEmptySubsequences: true) {
            if part == "." { continue }
            if part == "..", let last = parts.last, last != ".." { parts.removeLast() } else { parts.append(part) }
        }
        return parts.joined(separator: "/") + (path.hasSuffix("/") && !parts.isEmpty ? "/" : "")
    }

    private static func relative(from directory: String, to target: String) -> String {
        let from = directory.split(separator: "/"), to = target.split(separator: "/", omittingEmptySubsequences: false)
        var common = 0
        while common < from.count, common < to.count - 1, from[common] == to[common] { common += 1 }
        let up = Array(repeating: "..", count: from.count - common)
        return (up + to[common...].map(String.init)).joined(separator: "/")
    }

    private static func linkedWorktrees(_ repository: URL) -> [String] {
        let folder = repository.appending(path: ".git/worktrees")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.compactMap { name in
            guard let text = try? String(contentsOf: folder.appending(path: name + "/gitdir"), encoding: .utf8) else { return nil }
            let gitFile = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return gitFile.hasSuffix("/.git") ? String(gitFile.dropLast(5)) : gitFile
        }
    }

    private static func adoption(slug: String, from: String, to: String, base: String, decision: String?,
                                 moves: [String: String], added: [String]) -> String {
        let renamed = moves.isEmpty ? "no delta moved or renamed" : "\(moves.count) delta files moved or renamed into `deltas/`"
        let files = added.isEmpty ? "" : ", added \(added.map { "`\($0)`" }.joined(separator: ", "))"
        let stays = from == to
        let place = stays ? "the repository stays at `\(to)`" : "moved the repository from `\(from)` to `\(to)`"
        let effects = stays ? "none outside this repository" : "the old folder no longer exists, and nothing links to it. Tools that stored the old path need the new one"
        let rollback = stays ? "run `halcyon scope unassign` on this folder and revert this commit"
            : "move the folder back, run `git worktree repair`, and revert this commit"
        return """
            # Adopt the Halcyon scope layout

            - **Status:** applied
            - **Owner decision:** \(decision ?? "pending")
            - **Authority:** the owner, through `halcyon scope migrate`
            - **Base revision:** \(base)
            - **What:** \(place); \(renamed)\(files). Old deltas keep their contents; only links to moved files changed
            - **Why:** make this repository a Halcyon scope named `\(slug)`
            - **Effects:** \(effects). Deltas older than this one are history: `halcyon scope check` holds only later deltas to the template
            - **Evidence:** none
            - **Rollback:** \(rollback)

            """
    }
}
