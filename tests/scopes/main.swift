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
    #if os(Linux)
    let root = "/srv/halcyon"
    #else
    let root = home.path + "/halcyon"
    #endif
    try require(defaults.root.path == root && defaults.extraRoots.isEmpty && defaults.ssh == nil && defaults.machines.isEmpty && defaults.prefix == nil, "defaults")
    try require(defaults.machineScope?.lastPathComponent == "box", "machine scope from hostname")
    try require(try ScopeMachine.load(home: home, hostname: "scopes").machineScope == nil, "hostname scopes refused")
    let file = defaults.settings.appending(path: "machine.json")
    try write(#"{"version": 2}"#, file)
    try fails("rejects an unknown settings version") { _ = try ScopeMachine.load(home: home, hostname: "box") }
    try write(#"{"version": 1, "extraRoots": ["relative"]}"#, file)
    try fails("rejects a relative root") { _ = try ScopeMachine.load(home: home, hostname: "box") }
    try write(#"{"version": 1, "machines": ["vm"], "hosts": {"other": "vm-key"}}"#, file)
    try fails("rejects a host for an unknown machine") { _ = try ScopeMachine.load(home: home, hostname: "box") }
    try write(#"{"version": 1, "machines": ["vm"], "hosts": {"vm": "-oProxyCommand=x"}}"#, file)
    try fails("rejects a host that is an option") { _ = try ScopeMachine.load(home: home, hostname: "box") }
    for bad in ["#(date)", "", "Cmd Q"] {
        try write(#"{"version": 1, "prefix": "\#(bad)"}"#, file)
        try require((try? ScopeMachine.load(home: home, hostname: "h")) == nil, "a prefix is a chord")
    }
    try write(#"{"version": 1, "prefix": "Cmd+Q"}"#, file)
    try require(try ScopeMachine.load(home: home, hostname: "h").prefix == "Cmd+Q", "prefix")
    try write(#"{"version": 1, "machines": ["vm"], "hosts": {"vm": "vm-key"}}"#, file)
    try require(try ScopeMachine.load(home: home, hostname: "box").hosts == ["vm": "vm-key"], "machine host")
    // Named, so the tests never touch the real root on Linux. There the owner creates it; Halcyon does not.
    try write(#"{"version": 1, "root": "~/halcyon", "extraRoots": ["~/projects"]}"#, file)
    try FileManager.default.createDirectory(at: home.appending(path: "halcyon/scopes"), withIntermediateDirectories: true)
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
    // A folder the owner chose, anywhere.
    let chosen = machine.root.deletingLastPathComponent().appending(path: "elsewhere/deep", directoryHint: .isDirectory)
    try fails("a missing folder") {
        _ = try ScopeCreation.create(slug: "notes", context: "personal", remote: nil, machine: machine, now: now, git: git, in: chosen)
    }
    try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true)
    let notes = try ScopeCreation.create(slug: "notes", context: "personal", remote: nil, machine: machine, now: now, git: git, in: chosen)
    try require(notes.path == chosen.appending(path: "notes").path
                && codes(ScopeCheck.run(notes, context: "personal", git: git)) == ["no-remote"], "a scope in a chosen folder")
    try require(try FileManager.default.contentsOfDirectory(atPath: chosen.path) == ["notes"], "nothing else in the chosen folder")
    _ = try ScopeRegistry.unassign(notes, machine)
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

func inventory(_ machine: ScopeMachine) throws {
    let dir = sandbox.appending(path: "listed", directoryHint: .isDirectory)
    for (name, text) in [("HAL-DELTA-0002.md", "# Two\n"), ("HAL-DELTA-0010.md", "no title\n"), ("TEMPLATE.md", "- **Status:** applied\n"),
                         ("2026-01-01T00-00-00Z-a.md", "# `A`\n\n- **Status:** applied\n"), ("2026-02-01T00-00-00Z-b.md", "# B\n| Status | Applied |\n"),
                         ("2026-03-01T00-00-00Z-c.md", "# C\n**Status** — Proposed for review\n"), ("2026-04-01T00-00-00Z-d.md", "# D\nDate: x. Status: user-approved change\n"),
                         ("2026-05-01T00-00-00Z-e.md", "# E\n- **Status:** in progress\n")] {
        try write(text, dir.appending(path: "deltas/" + name))
    }
    let found = ScopeDiscovery.inventory(dir)
    try require(found.map(\.title) == ["E", "C", "B", "A", "D", "HAL-DELTA-0010", "Two"], "deltas by status, then newest: \(found)")
    try require(found.map(\.status) == ["in progress", "proposed", "applied", "applied", nil, nil, nil] && found[4].said == "user-approved change"
                && found[5].said == nil && found[3].file == "deltas/2026-01-01T00-00-00Z-a.md", "only template statuses: \(found)")
    try require(ScopeCheck.status("appliedish") == nil && ScopeCheck.status("Superseded by `deltas/x.md`") == "superseded", "whole words")
}

func discovery(_ machine: ScopeMachine, site: URL, old: URL) throws {
    try FileManager.default.createDirectory(at: machine.extraRoots[0].appending(path: "plain/.git"),
                                            withIntermediateDirectories: true)
    let gone = sandbox.appending(path: "gone", directoryHint: .isDirectory)
    try ScopeRegistry.assign(gone, to: "work", machine)
    try require(ScopeDiscovery.latest(["2026-12-20T09-11-16Z-adopt-scope.md", "HAL-DELTA-0036.md"]) == "2026-12-20T09-11-16Z-adopt-scope.md"
                && ScopeDiscovery.latest(["0001.md", "0002.md"]) == "0002.md", "a timestamped delta is the latest")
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

func migration(_ machine: ScopeMachine) throws {
    try require(ScopeMigration.slugify("2026-12-05-keyboard-only-development") == "keyboard-only-development", "date dropped")
    try require(ScopeMigration.slugify("selectable-cadence-profiles_2026-10-04_00-09-08_EST") == "selectable-cadence-profiles",
                "timestamp and zone dropped")
    try require(ScopeMigration.slugify("EVT-DELTA-0025") == "evt-delta-0025", "numbers kept")
    let repo = machine.extraRoots[0].appending(path: "Proj", directoryHint: .isDirectory)
    try write("# Proj\n\nSee [first](docs/deltas/0001-first.md) and [keys](docs/deltas/2026-12-05-keys.md#why).\n",
              repo.appending(path: "SPEC.md"))
    try write("Deltas live in docs/deltas.\n", repo.appending(path: "AGENTS.md"))
    try write("# Guide\n[first](deltas/0001-first.md) [web](https://example.invalid/docs/deltas/x.md)\n",
              repo.appending(path: "docs/guide.md"))
    try write("# First\n[spec](../../SPEC.md#purpose) [guide](../guide.md) [next](2026-12-05-keys.md)\n",
              repo.appending(path: "docs/deltas/0001-first.md"))
    try write("# Keys\n", repo.appending(path: "docs/deltas/2026-12-05-keys.md"))
    try write("# Register\n", repo.appending(path: "docs/deltas/README.md"))
    try write("notes\n", repo.appending(path: "NOTES.md"))
    _ = try git(["init", "-q"], repo)
    _ = try git(["add", "-A"], repo)
    _ = try git(["commit", "-q", "-m", "start"], repo)
    _ = try git(["worktree", "add", "-q", "-b", "side", repo.appending(path: ".smoke/side").path], repo)
    try write("work in progress\n", repo.appending(path: "docs/deltas/draft.md"))
    try write("notes, edited\n", repo.appending(path: "NOTES.md"))
    let now = Date(timeIntervalSince1970: 1_797_800_000)
    try fails("migrating a scope that already exists") {
        _ = try ScopeMigration.migrate(repo, slug: "site", context: "personal", keepNames: false, decision: nil,
                                       machine: machine, now: now, git: git)
    }
    let result = try ScopeMigration.migrate(repo, slug: "proj", context: "personal", keepNames: false,
                                            decision: "\"you can move whatever\" (2026-12-20)", machine: machine, now: now, git: git,
                                            home: repo.deletingLastPathComponent().path)
    let to = result.path
    let record = try String(contentsOf: to.appending(path: "deltas/\(ScopeTemplates.stamp(now))-adopt-scope.md"), encoding: .utf8)
    try require(record.contains("from `~/\(repo.lastPathComponent)`") && !record.contains(repo.deletingLastPathComponent().path),
                "the adoption record names folders from the home")
    try require(!FileManager.default.fileExists(atPath: repo.path) && to.lastPathComponent == "proj", "folder moved")
    let first = try require1(result.renamed["docs/deltas/0001-first.md"]), keys = try require1(result.renamed["docs/deltas/2026-12-05-keys.md"])
    try require(ScopeCheck.validName(String(first.dropFirst(7))) && first.hasSuffix("-0001-first.md")
                && keys.hasSuffix("-keys.md") && result.renamed["docs/deltas/README.md"] == "deltas/README.md", "renamed \(result.renamed)")
    let spec = try String(contentsOf: to.appending(path: "SPEC.md"), encoding: .utf8)
    try require(spec.contains("](\(first))") && spec.contains("](\(keys)#why)"), "SPEC links \(spec)")
    let moved = try String(contentsOf: to.appending(path: first), encoding: .utf8)
    try require(moved.contains("](../SPEC.md#purpose)") && moved.contains("](../docs/guide.md)")
                && moved.contains("](\(keys.dropFirst(7)))"), "moved delta links \(moved)")
    let guide = try String(contentsOf: to.appending(path: "docs/guide.md"), encoding: .utf8)
    try require(guide.contains("](../\(first))") && guide.contains("https://example.invalid/docs/deltas/x.md"), "guide links")
    try require(try String(contentsOf: to.appending(path: "AGENTS.md"), encoding: .utf8) == "Deltas live in deltas.\n", "AGENTS updated")
    try require(result.added.contains("CONTRIBUTING.md") && result.added.contains("deltas/TEMPLATE.md")
                && result.skipped == ["docs/deltas/draft.md (not committed, left as is)"], "added \(result.added) skipped \(result.skipped)")
    let status = try git(["status", "--porcelain"], to)
    try require(status == " M NOTES.md\n?? .smoke/\n?? docs/deltas/\n", "only the owner's edits remain: \(status)")
    try require(try git(["log", "--format=%s"], to) == "docs: adopt the Halcyon scope layout\nstart\n", "one migration commit")
    try require(try git(["-C", to.appending(path: ".smoke/side").path, "status", "--porcelain"], to).isEmpty, "worktree repaired")
    try require(codes(ScopeCheck.run(to, context: "personal", git: git)) == ["no-remote"], "history is exempt")
    try require(ScopeRegistry.context(of: to, in: try ScopeRegistry.contexts(machine)) == "personal", "migrated scope registered")
    // A later delta with a bad name is checked; a SPEC change without a delta is reported.
    try write("- **Status:** applied\n", to.appending(path: "deltas/later.md"))
    try write("# Proj, changed\n", to.appending(path: "SPEC.md"))
    _ = try git(["commit", "-q", "-m", "spec only", "--", "SPEC.md"], to)
    try require(codes(ScopeCheck.run(to, context: "personal", git: git))
                == ["delta-name", "delta-fields", "spec-without-delta", "no-remote"], "later problems")

    // Numbered names stay when asked, as for Halcyon itself.
    let numbered = machine.extraRoots[0].appending(path: "numbered", directoryHint: .isDirectory)
    try write("# N\n", numbered.appending(path: "SPEC.md"))
    try write("# 1\n", numbered.appending(path: "docs/deltas/HAL-DELTA-0001.md"))
    _ = try git(["init", "-q"], numbered)
    _ = try git(["add", "-A"], numbered)
    _ = try git(["commit", "-q", "-m", "start"], numbered)
    let kept = try ScopeMigration.migrate(numbered, slug: "numbered", context: "personal", keepNames: true, decision: nil,
                                          machine: machine, now: now, git: git)
    try require(kept.renamed == ["docs/deltas/HAL-DELTA-0001.md": "deltas/HAL-DELTA-0001.md"], "numbered names kept")
    try require(!FileManager.default.fileExists(atPath: kept.path.appending(path: "docs/deltas").path), "empty docs/deltas removed")
    try require(codes(ScopeCheck.run(kept.path, context: "personal", git: git)) == ["no-remote"], "numbered history exempt")

    // In place: the folder, its worktrees and the owner's edits stay as they are.
    let live = machine.extraRoots[0].appending(path: "live", directoryHint: .isDirectory)
    try write("# Live\n", live.appending(path: "SPEC.md"))
    try write("# 1\n", live.appending(path: "deltas/2026-12-08T020436Z_first.md"))
    _ = try git(["init", "-q"], live)
    _ = try git(["add", "-A"], live)
    _ = try git(["commit", "-q", "-m", "start"], live)
    try write("# Live, edited\n", live.appending(path: "SPEC.md"))
    let stayed = try ScopeMigration.migrate(live, slug: "live", context: "personal", keepNames: true, inPlace: true, decision: nil,
                                            machine: machine, now: now, git: git)
    let note = try String(contentsOf: live.appending(path: "deltas/\(ScopeTemplates.stamp(now))-adopt-scope.md"), encoding: .utf8)
    try require(stayed.path == live && note.contains("the repository stays at `\(live.path)`") && !note.contains("no longer exists"), "adopted in place: \(note)")
    try require(try git(["status", "--porcelain"], live) == " M SPEC.md\n", "in place, the owner's edits remain")
    try require(ScopeRegistry.context(of: live, in: try ScopeRegistry.contexts(machine)) == "personal", "scope in place registered")
    try require(codes(ScopeCheck.run(live, context: "personal", git: git)) == ["no-remote"], "in place, history is exempt")

    // A worktree inside its repository's folder goes by the repository's name. One deeper keeps its own.
    for path in ["main", "feat/side"] { _ = try git(["worktree", "add", "-q", "--detach", live.appending(path: path).path], live) }
    try require(["", "main", "feat/side"].map { ScopeName.of(live.appending(path: $0, directoryHint: .isDirectory)) } == ["live", "live", "side"], "worktree names")
}

func require1<T>(_ value: T?) throws -> T {
    guard let value else { throw Failure(check: "missing value") }
    return value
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
    try inventory(machine)
    try discovery(machine, site: site, old: old)
    try migration(machine)
    print("PASS · scopes")
} catch let failure as Failure {
    print("Scope checks failed · \(failure.check)")
    exit(1)
} catch {
    print("Scope checks failed · \(error)")
    exit(1)
}
