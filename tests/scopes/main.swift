import Foundation
import Scopes

// Offline scope checks. Temporary homes only; git runs with no system or global config,
// so nothing reads the owner's settings, Contexts or repositories.

struct Failure: Error { let check: String }

func require(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    if try !condition() { throw Failure(check: message) }
}

func fails(_ message: String, _ body: () throws -> Void) throws {
    do { try body() } catch { return }
    throw Failure(check: message)
}

let sandbox = FileManager.default.temporaryDirectory.appending(path: "halcyon-scope-check-" + UUID().uuidString)
let fixtureEnvironment = [
    "HOME": sandbox.path, "PATH": "/usr/bin:/bin", "LC_ALL": "C", "GIT_CONFIG_NOSYSTEM": "1",
    "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_AUTHOR_NAME": "Fixture", "GIT_AUTHOR_EMAIL": "fixture@example.invalid",
    "GIT_COMMITTER_NAME": "Fixture", "GIT_COMMITTER_EMAIL": "fixture@example.invalid",
]

let git: GitRunner = { arguments, directory in
    let task = Process()
    task.executableURL = URL(filePath: "/usr/bin/git")
    task.arguments = ["-c", "init.defaultBranch=main", "-c", "commit.gpgsign=false"] + arguments
    task.currentDirectoryURL = directory
    task.environment = fixtureEnvironment
    let output = Pipe()
    task.standardOutput = output
    task.standardError = FileHandle.nullDevice
    try task.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { throw ScopeError("git \(arguments.joined(separator: " ")) failed") }
    return String(decoding: data, as: UTF8.self)
}

func write(_ text: String, _ url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url)
}

func codes(_ findings: [ScopeFinding]) -> [String] { findings.map(\.code) }

func names() throws {
    for good in ["a", "personal", "work-2", "x1-y2-z3"] { try require(ScopeName.valid(good, limit: 32), "valid \(good)") }
    for bad in ["", "Work", "a--b", "-a", "a-", "a_b", "a b", "ä", String(repeating: "a", count: 33)] {
        try require(!ScopeName.valid(bad, limit: 32), "invalid \(bad)")
    }
    try require(ScopeCheck.validName("2026-12-19T21-04-05Z-create-scope.md"), "delta name")
    for bad in ["HAL-DELTA-0036.md", "2026-12-19-create.md", "2026-12-19T21-04-05Z-.md", "2026-12-19T21-04-05Z-Bad.md",
                "2026-12-19T21:04:05Z-x.md", "2026-12-19T21-04-05Z-x.txt"] {
        try require(!ScopeCheck.validName(bad), "invalid delta name \(bad)")
    }
    try require(ScopeTemplates.stamp(Date(timeIntervalSince1970: 1_797_714_245)) == "2026-12-19T21-04-05Z", "UTC stamp")
    try require(ScopeCheck.fieldProblems(ScopeTemplates.creation(slug: "x", context: "y")).isEmpty, "creation delta is complete")
    try require(ScopeCheck.fieldProblems("- **Status:** draft\n") == Array(ScopeCheck.fields.dropFirst()) + ["Status \"draft\""],
                "missing fields and an unknown status")
    try require(ScopeCheck.fieldProblems(ScopeTemplates.delta.replacingOccurrences(
        of: "proposed | accepted", with: "superseded by `deltas/x.md` | accepted")).isEmpty, "superseded status")
}

func machine() throws -> ScopeMachine {
    let home = sandbox.appending(path: "home", directoryHint: .isDirectory)
    let defaults = try ScopeMachine.load(home: home, hostname: "Box.local")
    try require(defaults.root.path == home.appending(path: "halcyon").path && defaults.extraRoots.isEmpty, "default root")
    try require(defaults.machineScope?.lastPathComponent == "box", "machine scope from hostname")
    try require(try ScopeMachine.load(home: home, hostname: "scopes").machineScope == nil, "hostname scopes refused")
    let file = defaults.settings.appending(path: "machine.json")
    try write(#"{"version": 2}"#, file)
    try fails("rejects an unknown settings version") { _ = try ScopeMachine.load(home: home, hostname: "box") }
    try write(#"{"version": 1, "extraRoots": ["relative"]}"#, file)
    try fails("rejects a relative root") { _ = try ScopeMachine.load(home: home, hostname: "box") }
    try write(#"{"version": 1, "extraRoots": ["~/projects"]}"#, file)
    let loaded = try ScopeMachine.load(home: home, hostname: "box")
    try require(loaded.extraRoots.map(\.path) == [home.appending(path: "projects").path], "extra root expands ~")
    return loaded
}

func registry(_ machine: ScopeMachine) throws {
    try require(try ScopeRegistry.contexts(machine).isEmpty, "no Contexts at first")
    try ScopeRegistry.create("personal", machine)
    try ScopeRegistry.create("work", machine)
    try fails("duplicate Context") { try ScopeRegistry.create("work", machine) }
    try fails("invalid Context") { try ScopeRegistry.create("Work", machine) }
    // Fields a later stage adds survive a rewrite.
    let file = machine.settings.appending(path: "contexts/work.json")
    try write(#"{"version": 1, "accounts": [{"id": "api"}], "scopes": []}"#, file)
    let scope = sandbox.appending(path: "registered", directoryHint: .isDirectory)
    try ScopeRegistry.assign(scope, to: "work", machine)
    try fails("one Context per scope") { try ScopeRegistry.assign(scope, to: "personal", machine) }
    let text = try String(contentsOf: file, encoding: .utf8)
    try require(text.contains("\"accounts\"") && text.contains(ScopeRegistry.canonical(scope)), "unknown fields kept")
    try require(try ScopeRegistry.unassign(scope, machine) == "work", "unassign names the Context")
    try fails("unassign twice") { try ScopeRegistry.unassign(scope, machine) }
}

func creation(_ machine: ScopeMachine) throws -> URL {
    let now = Date(timeIntervalSince1970: 1_797_714_245)
    try fails("unknown Context") {
        _ = try ScopeCreation.create(slug: "site", context: "nope", remote: nil, machine: machine, now: now, git: git)
    }
    try fails("bad remote") {
        _ = try ScopeCreation.create(slug: "site", context: "personal", remote: "--upload-pack=x", machine: machine,
                                     now: now, git: git)
    }
    let broken: GitRunner = { arguments, directory in
        if arguments.first == "commit" { throw ScopeError("commit refused") }
        return try git(arguments, directory)
    }
    try fails("a failed commit fails creation") {
        _ = try ScopeCreation.create(slug: "site", context: "personal", remote: nil, machine: machine, now: now, git: broken)
    }
    let parent = machine.root.appending(path: "scopes")
    try require(try FileManager.default.contentsOfDirectory(atPath: parent.path).isEmpty, "failure leaves nothing behind")

    let site = try ScopeCreation.create(slug: "site", context: "personal", remote: "git@example.invalid:site.git",
                                        machine: machine, now: now, git: git)
    try fails("existing scope") {
        _ = try ScopeCreation.create(slug: "site", context: "personal", remote: nil, machine: machine, now: now, git: git)
    }
    for file in ["SPEC.md", "AGENTS.md", "CONTRIBUTING.md", "deltas/TEMPLATE.md", "deltas/2026-12-19T21-04-05Z-create-scope.md"] {
        try require(FileManager.default.fileExists(atPath: site.appending(path: file).path), "created \(file)")
    }
    try require(try git(["log", "--format=%s"], site) == "docs: create the site scope\n", "one first commit")
    try require(try git(["status", "--porcelain"], site).isEmpty, "everything committed")
    try require(ScopeCheck.run(site, context: "personal", git: git).isEmpty, "a new scope passes its check")
    try require(ScopeRegistry.context(of: site, in: try ScopeRegistry.contexts(machine)) == "personal", "registered")
    return site
}

func legacy(_ machine: ScopeMachine) throws -> URL {
    // An older scope in the extra root: docs/deltas, a SPEC change without a delta, a nested scope, no remote.
    let old = machine.extraRoots[0].appending(path: "old", directoryHint: .isDirectory)
    try write("# Old\n", old.appending(path: "SPEC.md"))
    try write("# Agents\n", old.appending(path: "AGENTS.md"))
    try write("# 1\n", old.appending(path: "docs/deltas/0001.md"))
    try write("# Inner\n", old.appending(path: "tools/inner/SPEC.md"))
    try write("# d\n", old.appending(path: "tools/inner/deltas/x.md"))
    _ = try git(["init", "-q"], old)
    _ = try git(["add", "-A"], old)
    _ = try git(["commit", "-q", "-m", "start"], old)
    try write("# Old, changed\n", old.appending(path: "SPEC.md"))
    _ = try git(["commit", "-q", "-am", "change the spec alone"], old)
    let findings = ScopeCheck.run(old, context: nil, git: git)
    try require(codes(findings) == ["missing-file", "legacy-deltas", "spec-without-delta", "no-remote", "nested-scope", "no-context"],
                "legacy findings \(codes(findings))")
    try require(findings[0].detail == "CONTRIBUTING.md" && findings[4].detail == "tools/inner", "finding details")
    try require(findings[2].detail.count == 7, "names the bare commit")

    // Bad names and fields in root deltas.
    let messy = machine.extraRoots[0].appending(path: "messy", directoryHint: .isDirectory)
    try write("# Messy\n", messy.appending(path: "SPEC.md"))
    try write("- **Status:** done\n", messy.appending(path: "deltas/notes.md"))
    let found = ScopeCheck.run(messy, context: "work", git: git)
    try require(codes(found) == ["not-git", "missing-file", "missing-file", "delta-name", "delta-fields"],
                "messy findings \(codes(found))")
    try require(found[4].detail.hasPrefix("notes.md (Owner decision,") && found[4].detail.hasSuffix("Status \"done\")"),
                "field details")
    return old
}

func discovery(_ machine: ScopeMachine, site: URL, old: URL) throws {
    try FileManager.default.createDirectory(at: machine.extraRoots[0].appending(path: "plain/.git"),
                                            withIntermediateDirectories: true)
    let gone = sandbox.appending(path: "gone", directoryHint: .isDirectory)
    try ScopeRegistry.assign(gone, to: "work", machine)
    let scopes = ScopeDiscovery.scan(machine, contexts: try ScopeRegistry.contexts(machine))
    try require(scopes.map(\.name) == ["gone", "old", "site"], "found \(scopes.map(\.name))")
    try require(!scopes[0].exists && scopes[0].context == "work", "a registered folder that is gone")
    try require(scopes[1].context == nil && scopes[1].layout == .docs && scopes[1].latestDelta == "0001.md"
                && scopes[1].branch == "main" && !scopes[1].remote, "legacy summary")
    try require(scopes[2].context == "personal" && scopes[2].remote && scopes[2].layout == .root
                && scopes[2].latestDelta == "2026-12-19T21-04-05Z-create-scope.md", "new scope summary")
    // A worktree has a .git file; its branch is its own, its remote is shared.
    let tree = sandbox.appending(path: "tree", directoryHint: .isDirectory)
    _ = try git(["worktree", "add", "-q", "-b", "feature", tree.path], site)
    let summary = ScopeDiscovery.summary(tree, context: nil)
    try require(summary.branch == "feature" && summary.remote, "worktree summary")
}

do {
    try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: sandbox) }
    try names()
    let machine = try machine()
    try registry(machine)
    let site = try creation(machine)
    let old = try legacy(machine)
    try discovery(machine, site: site, old: old)
    print("PASS · scopes")
} catch let failure as Failure {
    print("Scope checks failed · \(failure.check)")
    exit(1)
} catch {
    print("Scope checks failed · \(error)")
    exit(1)
}
