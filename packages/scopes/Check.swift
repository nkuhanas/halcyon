import Foundation

/// One problem `halcyon scope check` reports. The check never changes the scope.
package struct ScopeFinding: Codable, Equatable, Sendable {
    package let code: String
    package let detail: String
    package init(_ code: String, _ detail: String) {
        self.code = code
        self.detail = detail
    }
}

package enum ScopeCheck {
    package static let fields = ["Status", "Owner decision", "Authority", "Base revision", "What", "Why",
                                 "Effects", "Evidence", "Rollback"]
    package static let statuses = ["proposed", "accepted", "in progress", "applied", "rejected", "superseded"]
    /// The template status these words start with, as a whole word.
    package static func status(_ words: String) -> String? {
        let words = words.lowercased()
        return statuses.first { words.hasPrefix($0) && words.dropFirst($0.count).first?.isLetter != true }
    }
    private static let skipped: Set = ["node_modules", "build", "dist", "target", "vendor", "Pods", "DerivedData"]

    package static func run(_ dir: URL, context: String?, git: GitRunner) -> [ScopeFinding] {
        let manager = FileManager.default
        var findings: [ScopeFinding] = []
        let isRepository = manager.fileExists(atPath: dir.appending(path: ".git").path)
        if !isRepository { findings.append(ScopeFinding("not-git", "the folder is not a git repository")) }
        for file in ["SPEC.md", "AGENTS.md", "CONTRIBUTING.md"] where !manager.fileExists(atPath: dir.appending(path: file).path) {
            findings.append(ScopeFinding("missing-file", file))
        }
        let layout = ScopeDiscovery.layout(dir)
        switch layout {
        case .none: findings.append(ScopeFinding("missing-file", "deltas/"))
        case .docs: findings.append(ScopeFinding("legacy-deltas",
                                                 "deltas live in docs/deltas/. Names and fields are checked only in deltas/"))
        case .root: findings += deltas(dir, since: isRepository ? adoption(dir, git: git) : nil, git: git)
        }
        if isRepository {
            findings += history(dir, since: adoption(dir, git: git), git: git)
            if let remotes = try? git(["remote"], dir), remotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                findings.append(ScopeFinding("no-remote", "no git remote is set"))
            }
        }
        let nested = nestedScopes(dir)
        if !nested.isEmpty { findings.append(ScopeFinding("nested-scope", list(nested))) }
        if context == nil { findings.append(ScopeFinding("no-context", "assign one with `halcyon scope assign`")) }
        return findings
    }

    /// `YYYY-MM-DDTHH-MM-SSZ-slug.md`, in UTC.
    package static func validName(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        guard bytes.count > 25, name.hasSuffix(".md") else { return false }
        let shape = Array("dddd-dd-ddTdd-dd-ddZ-".utf8)
        for (index, expected) in shape.enumerated() {
            let byte = bytes[index]
            guard expected == UInt8(ascii: "d") ? (0x30...0x39).contains(byte) : byte == expected else { return false }
        }
        return ScopeName.valid(String(decoding: bytes[21..<(bytes.count - 3)], as: UTF8.self), limit: 80)
    }

    /// Fields missing from a delta, and whether its status is one the template allows.
    package static func fieldProblems(_ text: String) -> [String] {
        var present: [String: String] = [:]
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) where line.hasPrefix("- **") {
            let rest = line.dropFirst(4)
            guard let end = rest.range(of: "**") else { continue }
            var name = String(rest[..<end.lowerBound])
            if name.hasSuffix(":") { name.removeLast() }
            present[name] = rest[end.upperBound...].trimmingCharacters(in: .whitespaces)
        }
        var problems = fields.filter { present[$0] == nil }
        if let status = present["Status"]?.lowercased(), self.status(status) == nil {
            problems.append("Status \"\(status)\"")
        }
        return problems
    }

    /// The commit that added the creation or adoption delta. Deltas and SPEC changes before it are history.
    private static func adoption(_ dir: URL, git: GitRunner) -> String? {
        let out = try? git(["log", "--diff-filter=A", "--no-renames", "--format=%H", "--",
                            "deltas/*-create-scope.md", "deltas/*-adopt-scope.md"], dir)
        return out?.split(separator: "\n").last.map(String.init)
    }

    private static func deltas(_ dir: URL, since adoption: String?, git: GitRunner) -> [ScopeFinding] {
        var names = ScopeDiscovery.deltas(dir, .root)
        if let adoption {
            let later = (try? git(["log", "\(adoption)..HEAD", "--diff-filter=A", "--no-renames", "--name-only", "--format=",
                                   "--", "deltas/"], dir)) ?? ""
            let untracked = (try? git(["ls-files", "--others", "--exclude-standard", "--", "deltas/"], dir)) ?? ""
            let recent = Set((later + "\n" + untracked).split(separator: "\n").map { String($0.dropFirst(7)) })
            names = names.filter(recent.contains)
        }
        var findings: [ScopeFinding] = []
        let misnamed = names.filter { !validName($0) }
        if !misnamed.isEmpty { findings.append(ScopeFinding("delta-name", list(misnamed))) }
        let incomplete = names.compactMap { name -> String? in
            guard let handle = FileHandle(forReadingAtPath: dir.appending(path: "deltas/" + name).path) else { return name + " (unreadable)" }
            defer { try? handle.close() }
            let text = String(decoding: (try? handle.read(upToCount: 65_536)) ?? Data(), as: UTF8.self)
            let problems = fieldProblems(text)
            return problems.isEmpty ? nil : "\(name) (\(problems.joined(separator: ", ")))"
        }
        if !incomplete.isEmpty { findings.append(ScopeFinding("delta-fields", list(incomplete))) }
        return findings
    }

    /// Commits since adoption, or among the last 500, that change SPEC.md without touching a delta.
    private static func history(_ dir: URL, since adoption: String?, git: GitRunner) -> [ScopeFinding] {
        let range = adoption.map { ["\($0)..HEAD"] } ?? ["-n", "500"]
        guard let log = try? git(["log"] + range + ["--no-renames", "--format=%x00%h", "--name-only"], dir) else {
            return [ScopeFinding("history-unreadable", "git log failed, so SPEC changes were not checked")]
        }
        let bare = log.split(separator: "\0").compactMap { chunk -> String? in
            let lines = chunk.split(separator: "\n")
            guard let commit = lines.first else { return nil }
            let files = lines.dropFirst()
            let spec = files.contains("SPEC.md")
            let delta = files.contains { $0.hasPrefix("deltas/") || $0.hasPrefix("docs/deltas/") }
            return spec && !delta ? String(commit) : nil
        }
        return bare.isEmpty ? [] : [ScopeFinding("spec-without-delta", list(bare))]
    }

    /// Scopes inside this one, at most four folders deep. Scopes do not nest (D57).
    private static func nestedScopes(_ dir: URL) -> [String] {
        // Track the relative path: listings can return /private/var where the caller said /var.
        var queue = [(dir, "")], found: [String] = [], visited = 0
        while !queue.isEmpty, visited < 5000 {
            let (folder, relative) = queue.removeFirst()
            let depth = relative.split(separator: "/").count
            visited += 1
            if depth > 0, FileManager.default.fileExists(atPath: folder.appending(path: "SPEC.md").path),
               ScopeDiscovery.layout(folder) != .none {
                found.append(relative)
                continue
            }
            guard depth < 4 else { continue }
            let children = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            queue += children.filter { ScopeDiscovery.directory($0) && !skipped.contains($0.lastPathComponent) }
                .map { ($0, relative.isEmpty ? $0.lastPathComponent : relative + "/" + $0.lastPathComponent) }
        }
        return found.sorted()
    }

    private static func list(_ items: [String]) -> String {
        let shown = items.prefix(5).joined(separator: ", ")
        return items.count > 5 ? "\(items.count): \(shown) and \(items.count - 5) more" : shown
    }
}
