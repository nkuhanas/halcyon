import Foundation
import Operations
import ProcessLaunch
import Scopes

// `halcyon`, the operations CLI (D57). Contexts and scopes work without a daemon; everything else goes
// through this machine's halcyond. Git runs with the caller's own environment, so the owner's identity applies.

let usage = """
    usage: halcyon context new <id>
           halcyon context list [--json]
           halcyon scope new <slug> --context <id> [--in <folder>] [--remote <url>] [--json]
           halcyon scope new --machine --context <id> [--remote <url>] [--json]
           halcyon scope migrate <path> --context <id> [--name <slug>] [--in-place] [--keep-names] [--decision <owner's words>]
           halcyon scope list [--json]
           halcyon scope check [path] [--json]
           halcyon scope assign <path> --context <id>
           halcyon scope unassign <path>

    """ + operationsUsage

struct Usage: Error {}

let git: GitRunner = { arguments, directory in
    let result = try Platform.run(["git"] + arguments, cwd: directory.path)
    guard result.status == 0 else {
        let reason = result.err.trimmingCharacters(in: .whitespacesAndNewlines)
        throw ScopeError("git \(arguments.first ?? "") failed: \(reason.isEmpty ? "status \(result.status)" : reason)")
    }
    return result.out
}

func emit(_ object: [String: Any]) throws {
    guard JSONSerialization.isValidJSONObject(object) else { throw ScopeError("the reply is not JSON") }
    let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    FileHandle.standardOutput.write(data + Data("\n".utf8))
}

/// Removes `--name value` from the arguments and returns the value.
func option(_ name: String, _ args: inout [String]) throws -> String? {
    guard let index = args.firstIndex(of: name) else { return nil }
    guard index + 1 < args.count else { throw Usage() }
    defer { args.removeSubrange(index...(index + 1)) }
    return args[index + 1]
}

func folder(_ path: String) -> URL {
    URL(filePath: path, directoryHint: .isDirectory, relativeTo: URL(filePath: FileManager.default.currentDirectoryPath, directoryHint: .isDirectory))
        .standardizedFileURL
}

/// The repository that holds the working directory, for `scope check` with no path.
func enclosingRepository() -> URL {
    var url = folder(".")
    while url.path != "/" {
        if FileManager.default.fileExists(atPath: url.appending(path: ".git").path) { return url }
        url.deleteLastPathComponent()
    }
    return folder(".")
}

func tilde(_ url: URL, _ home: String) -> String {
    url.path.hasPrefix(home + "/") ? "~" + url.path.dropFirst(home.count) : url.path
}

/// Claude Code keeps sessions and memory per folder, and Codex trusts folders by path. Follow the move.
func moveAgentHistory(from old: URL, to new: URL, home: String) -> [String] {
    func key(_ url: URL) -> String { String(url.path.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }) }
    let projects = URL(filePath: home).appending(path: ".claude/projects", directoryHint: .isDirectory)
    let from = projects.appending(path: key(old)), to = projects.appending(path: key(new))
    var notes: [String] = []
    if FileManager.default.fileExists(atPath: from.path) {
        if FileManager.default.fileExists(atPath: to.path) {
            notes.append("Claude history kept at \(from.path): \(to.path) exists")
        } else if (try? FileManager.default.moveItem(at: from, to: to)) != nil {
            notes.append("Claude history moved to \(to.path)")
        } else {
            notes.append("Claude history not moved from \(from.path)")
        }
    }
    // Codex trusts projects by path, one `[projects."<path>"]` table each.
    let config = URL(filePath: home).appending(path: ".codex/config.toml")
    if let text = try? String(contentsOf: config, encoding: .utf8) {
        let header = "[projects.\"\(old.path)\"]"
        if text.contains(header) {
            let updated = text.replacingOccurrences(of: header, with: "[projects.\"\(new.path)\"]")
            notes.append((try? Data(updated.utf8).write(to: config, options: .atomic)) != nil
                         ? "Codex trust moved to \(new.path)" : "Codex trust not moved")
        }
    }
    return notes
}

func run(_ arguments: [String]) throws -> Int32 {
    var args = arguments
    let json = args.contains("--json")
    args.removeAll { $0 == "--json" }
    let home = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
    let machine = try ScopeMachine.load(home: URL(filePath: home, directoryHint: .isDirectory),
                                        hostname: ScopeMachine.localHostname)
    switch (args.first, args.dropFirst().first) {
    case ("context", "new"):
        guard args.count == 3 else { throw Usage() }
        try ScopeRegistry.create(args[2], machine)
        print("Created Context \(args[2])")
    case ("context", "list"):
        guard args.count == 2 else { throw Usage() }
        let contexts = try ScopeRegistry.contexts(machine)
        if json { try emit(["contexts": contexts.mapValues { ["scopes": $0] }]) }
        for (id, scopes) in contexts.sorted(by: { $0.key < $1.key }) where !json {
            print("\(id)\t\(scopes.count) scope\(scopes.count == 1 ? "" : "s")")
        }
    case ("scope", "new"):
        let context = try option("--context", &args), remote = try option("--remote", &args), parent = try option("--in", &args)
        let own = args.contains("--machine")
        args.removeAll { $0 == "--machine" }
        guard args.count == (own ? 2 : 3), let context else { throw Usage() }
        let path = try ScopeCreation.create(slug: own ? machine.hostname : args[2], context: context, remote: remote,
                                            machine: machine, now: Date(), git: git, machineScope: own,
                                            in: parent.map { URL(filePath: ScopeRegistry.canonical(folder($0)), directoryHint: .isDirectory) })
        if json { try emit(["path": path.path, "context": context]) } else { print("Created \(path.path)") }
    case ("scope", "list"):
        guard args.count == 2 else { throw Usage() }
        let scopes = ScopeDiscovery.scan(machine, contexts: try ScopeRegistry.contexts(machine))
        if json {
            try emit(["scopes": scopes.map { scope -> [String: Any] in
                ["name": scope.name, "path": scope.path.path, "context": scope.context ?? NSNull(),
                 "exists": scope.exists, "branch": scope.branch ?? NSNull(), "remote": scope.remote,
                 "deltas": scope.layout.rawValue, "latestDelta": scope.latestDelta ?? NSNull()]
            }])
            return 0
        }
        let rows = [["NAME", "CONTEXT", "BRANCH", "REMOTE", "LATEST DELTA", "PATH"]] + scopes.map {
            [$0.name, $0.context ?? "—", $0.exists ? $0.branch ?? "—" : "missing", $0.remote ? "yes" : "no",
             $0.latestDelta ?? "—", tilde($0.path, home)]
        }
        let widths = (0..<5).map { column in rows.map { $0[column].count }.max() ?? 0 }
        for row in rows {
            print(zip(row, widths).map { $0.padding(toLength: $1, withPad: " ", startingAt: 0) }.joined(separator: "  ")
                  + "  " + row[5])
        }
    case ("scope", "check"):
        guard args.count <= 3 else { throw Usage() }
        let path = args.count == 3 ? folder(args[2]) : enclosingRepository()
        guard FileManager.default.fileExists(atPath: path.path) else { throw ScopeError("\(path.path) does not exist") }
        let context = ScopeRegistry.context(of: path, in: try ScopeRegistry.contexts(machine))
        let findings = ScopeCheck.run(path, context: context, git: git)
        if json {
            try emit(["path": path.path, "context": context ?? NSNull(),
                      "findings": findings.map { ["code": $0.code, "detail": $0.detail] }])
        } else {
            print(findings.isEmpty ? "\(tilde(path, home)) · no problems" : tilde(path, home))
            for finding in findings { print("  \(finding.code) · \(finding.detail)") }
        }
        return findings.isEmpty ? 0 : 1
    case ("scope", "migrate"):
        let context = try option("--context", &args), name = try option("--name", &args)
        let decision = try option("--decision", &args)
        let keep = args.contains("--keep-names"), inPlace = args.contains("--in-place")
        args.removeAll { ["--keep-names", "--in-place"].contains($0) }
        guard args.count == 3, let context else { throw Usage() }
        let source = URL(filePath: ScopeRegistry.canonical(folder(args[2])), directoryHint: .isDirectory)
        let result = try ScopeMigration.migrate(source, slug: name ?? source.lastPathComponent.lowercased(), context: context,
                                                keepNames: keep, inPlace: inPlace, decision: decision, machine: machine, now: Date(), git: git, home: home)
        let history = inPlace ? [] : moveAgentHistory(from: source, to: result.path, home: home)
        if json {
            try emit(["path": result.path.path, "renamed": result.renamed, "added": result.added, "skipped": result.skipped,
                      "agentHistory": history])
        } else {
            print(inPlace ? "Adopted \(source.path)" : "Moved \(source.path) to \(result.path.path)")
            print("  \(result.renamed.count) deltas moved or renamed · added \(result.added.joined(separator: ", "))")
            for note in result.skipped + history { print("  \(note)") }
        }
    case ("scope", "assign"):
        let context = try option("--context", &args)
        guard args.count == 3, let context else { throw Usage() }
        let path = folder(args[2])
        guard ScopeDiscovery.isScope(path) else {
            throw ScopeError("\(path.path) is not a scope: it needs git, SPEC.md and a delta folder")
        }
        try ScopeRegistry.assign(path, to: context, machine)
        print("Assigned \(tilde(path, home)) to \(context)")
    case ("scope", "unassign"):
        guard args.count == 3 else { throw Usage() }
        let id = try ScopeRegistry.unassign(folder(args[2]), machine)
        print("Removed \(args[2]) from \(id)")
    default:
        guard let status = try operations(&args, json: json, machine: machine, home: home) else { throw Usage() }
        return status
    }
    return 0
}

do {
    // `hal` is this program under its short name: `halcyon open`.
    let short = URL(filePath: CommandLine.arguments[0]).lastPathComponent == "hal"
    // A window the window manager opens has a short path, without tmux.
    let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
    let more = [NSHomeDirectory() + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"].filter { !path.split(separator: ":").contains(Substring($0)) }
    setenv("PATH", ([path] + more).joined(separator: ":"), 1)
    exit(try run((short ? ["open"] : []) + CommandLine.arguments.dropFirst()))
} catch is Usage {
    FileHandle.standardError.write(Data(usage.utf8))
    exit(64)
} catch {
    FileHandle.standardError.write(Data("halcyon: \(error)\n".utf8))
    exit(2)
}
