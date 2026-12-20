import Foundation
import Scopes

// `halcyon`, the operations CLI. Stage 1 covers Contexts and scopes on this machine only (D57).
// Git runs with the caller's own environment, so the owner's identity and commit signing apply.

let usage = """
    usage: halcyon context new <id>
           halcyon context list [--json]
           halcyon scope new <slug> --context <id> [--remote <url>] [--json]
           halcyon scope list [--json]
           halcyon scope check [path] [--json]
           halcyon scope assign <path> --context <id>
           halcyon scope unassign <path>

    """

struct Usage: Error {}

let git: GitRunner = { arguments, directory in
    let task = Process()
    task.executableURL = URL(filePath: "/usr/bin/env")
    task.arguments = ["git"] + arguments
    task.currentDirectoryURL = directory
    let output = Pipe(), errors = Pipe()
    task.standardOutput = output
    task.standardError = errors
    try task.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    let message = errors.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else {
        let reason = String(decoding: message, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        throw ScopeError("git \(arguments.first ?? "") failed: \(reason.isEmpty ? "status \(task.terminationStatus)" : reason)")
    }
    return String(decoding: data, as: UTF8.self)
}

func emit(_ object: [String: Any]) throws {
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
        let context = try option("--context", &args), remote = try option("--remote", &args)
        guard args.count == 3, let context else { throw Usage() }
        let path = try ScopeCreation.create(slug: args[2], context: context, remote: remote, machine: machine,
                                            now: Date(), git: git)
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
        throw Usage()
    }
    return 0
}

do {
    exit(try run(Array(CommandLine.arguments.dropFirst())))
} catch is Usage {
    FileHandle.standardError.write(Data(usage.utf8))
    exit(64)
} catch {
    FileHandle.standardError.write(Data("halcyon: \(error)\n".utf8))
    exit(2)
}
