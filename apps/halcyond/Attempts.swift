import Darwin
import Foundation
import HalcyonActivity
import Operations

extension Daemon {
    // MARK: Launch

    /// Prepares the environment, writes the launch record and starts the runner in its own session.
    func start(_ engine: Engine, _ launch: Launch) {
        let dir = folder(engine.context, attempt: launch.attempt)
        do {
            _ = try FileManager.default.folder(dir)
            guard let account = accounts(engine.context).first(where: { $0.id == launch.account }) else { throw Failure("account \(launch.account) left the Context") }
            guard let executable = System.which(launch.vendor) else { throw Failure("\(launch.vendor) is not installed") }
            let (path, base, before) = try prepare(engine, launch)
            var instruction = launch.instruction
            if launch.resume == nil, let previous = launch.previous { instruction = try continuation(engine, previous: previous, path: path, base: base) + instruction }
            var env: [String: String] = ["HOME": home.path, "PATH": System.path, "TERM": "dumb", "HALCYON_ATTEMPT": launch.attempt,
                                         "HALCYON_SCOPE": launch.scope, "LANG": ProcessInfo.processInfo.environment["LANG"] ?? "en_US.UTF-8"]
            for key in ["USER", "LOGNAME", "SHELL", "TMPDIR", "LC_ALL", "LC_CTYPE"] { env[key] = ProcessInfo.processInfo.environment[key] }
            for (key, value) in account.variables(expanding: home.path) { env[key] = value }
            for (key, value) in routes(engine.context, names: launch.policy.routes) { env[key] = value }
            let arguments = launch.vendor == "claude"
                ? ClaudeStream.arguments(mode: launch.policy.claudeMode, resume: launch.resume, model: launch.model, settings: nil)
                : ["app-server"]
            var record: [String: Any] = [
                "attempt": launch.attempt, "job": launch.job, "nonce": launch.nonce, "generation": engine.generation, "vendor": launch.vendor,
                "account": account.id, "kind": account.kind, "folder": account.folder(home: home.path), "executable": executable,
                "arguments": arguments, "cwd": path, "env": env, "instruction": instruction, "environment": launch.environment.rawValue,
                "policy": launch.policy.json, "policyRevision": launch.policyRevision, "routes": launch.policy.routes,
                "base": base ?? NSNull(), "before": before, "halcyond": Self.version, "scope": launch.scope]
            if let resume = launch.resume { record["resume"] = resume }
            if let model = launch.model { record["model"] = model }
            if let sandbox = launch.policy.codexSandbox { record["codexSandbox"] = sandbox }
            if let approval = launch.policy.codexApproval { record["codexApproval"] = approval }
            try writeJSON(record, dir.appending(path: "launch.json"))
            FileManager.default.createFile(atPath: dir.appending(path: "spool.ndjson").path, contents: nil, attributes: [.posixPermissions: 0o600])
            let pid = try System.detach(halcyond, ["runner", dir.path], env: ["HOME": home.path, "PATH": System.path],
                                        cwd: dir.path, log: dir.appending(path: "runner.log").path)
            try engine.starting(launch.attempt, path: path, base: base, pid: pid, pidStart: System.started(pid))
            watch(engine, launch.attempt, pid: pid)
            journalActivity(.jobStarted)
        } catch {
            try? engine.finish(launch.attempt, .launchFailed, error: "\(error)", evidence: dir.path)
            journalActivity(.jobEnded, level: .warning, reason: .failed)
        }
    }

    /// The stable path of this executable, so hooks and runners survive upgrades.
    var halcyond: String {
        let stable = home.path + "/.local/bin/halcyond"
        return FileManager.default.isExecutableFile(atPath: stable) ? stable : System.executable
    }

    func prepare(_ engine: Engine, _ launch: Launch) throws -> (String, String?, String) {
        let git = { (args: [String], cwd: String) in try System.check(["git"] + args, cwd: cwd).trimmingCharacters(in: .whitespacesAndNewlines) }
        switch launch.environment {
        case .worktree:
            let path = settings.appending(path: "worktrees/\(engine.context)/\(launch.job)").path
            if !FileManager.default.fileExists(atPath: path) {
                _ = try FileManager.default.folder(URL(filePath: path).deletingLastPathComponent())
                let branch = "halcyon/\(launch.job)"
                if (try? git(["rev-parse", "--verify", "--quiet", branch], launch.scope)) != nil {
                    _ = try git(["worktree", "add", path, branch], launch.scope)
                } else {
                    _ = try git(["worktree", "add", "-b", branch, path, "HEAD"], launch.scope)
                }
            }
            return (path, try git(["rev-parse", "HEAD"], path), "")
        case .checkout, .host:
            return (launch.scope, try? git(["rev-parse", "HEAD"], launch.scope), (try? git(["status", "--porcelain"], launch.scope)) ?? "")
        }
    }

    /// Written from records alone: the instruction, the environment's state and the previous attempt's end. No summary.
    func continuation(_ engine: Engine, previous: String, path: String, base: String?) throws -> String {
        guard let row = try engine.attempt(previous) else { return "" }
        let branch = (try? System.check(["git", "rev-parse", "--abbrev-ref", "HEAD"], cwd: path))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "unknown"
        let status = (try? System.check(["git", "status", "--short"], cwd: path)) ?? ""
        let first = try engine.ledger.row("SELECT base_commit FROM attempts WHERE job=? ORDER BY number LIMIT 1", [row["job"] ?? .null])?["base_commit"]?.text
        let commits = first.flatMap { try? System.check(["git", "log", "--format=%h %s", "\($0)..HEAD"], cwd: path) } ?? ""
        let transcript = folder(engine.context, attempt: previous).appending(path: "transcript.jsonl").path
        return """
            Halcyon continuation note, written from records only.
            The previous attempt \(previous) ran on account \(row["account"]?.text ?? "?") and ended as \(row["state"]?.text ?? "?")\(row["error"]?.text.map { ": \($0)" } ?? "").
            Environment: \(path), branch \(branch), first base \(first ?? "unknown").
            Commits since that base:
            \(commits.isEmpty ? "(none)" : commits)
            Uncommitted changes:
            \(status.isEmpty ? "(none)" : status)
            The previous attempt's archived transcript: \(transcript)

            The job's instruction follows.

            """
    }

    // MARK: Following runners

    func watch(_ engine: Engine, _ attempt: String, pid: pid_t) {
        unwatch(attempt)
        let dir = folder(engine.context, attempt: attempt)
        let fd = open(dir.appending(path: "spool.ndjson").path, O_EVTONLY)
        var sources: [any DispatchSourceProtocol] = []
        if fd >= 0 {
            let spool = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend], queue: .main)
            spool.setEventHandler { MainActor.assumeIsolated { self.follow(engine, attempt) } }
            spool.setCancelHandler { close(fd) }
            spool.resume()
            sources.append(spool)
        }
        let exit = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        exit.setEventHandler { MainActor.assumeIsolated { self.runnerExited(engine, attempt) } }
        exit.resume()
        sources.append(exit)
        watchers[attempt] = sources
        follow(engine, attempt)
        // A runner that died before its exit source was armed.
        if kill(pid, 0) != 0 { runnerExited(engine, attempt) }
    }

    func unwatch(_ attempt: String) {
        watchers.removeValue(forKey: attempt)?.forEach { $0.cancel() }
    }

    /// Reads the spool from the last acknowledged offset.
    func follow(_ engine: Engine, _ attempt: String) {
        guard let row = try? engine.attempt(attempt) else { return }
        let dir = folder(engine.context, attempt: attempt)
        guard let handle = FileHandle(forReadingAtPath: dir.appending(path: "spool.ndjson").path) else { return }
        defer { try? handle.close() }
        let offset = UInt64(row["spool_offset"]?.int ?? 0)
        try? handle.seek(toOffset: offset)
        let data = handle.readDataToEndOfFile()
        guard let last = data.lastIndex(of: 10) else { return }
        for line in data[data.startIndex...last].split(separator: 10) {
            guard let event = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
            apply(engine, attempt, event)
        }
        try? engine.spool(attempt, offset: Int64(offset) + Int64(last - data.startIndex + 1))
    }

    func apply(_ engine: Engine, _ attempt: String, _ event: [String: Any]) {
        guard let row = try? engine.attempt(attempt), AttemptState(rawValue: row["state"]?.text ?? "")?.live == true else { return }
        let dir = folder(engine.context, attempt: attempt)
        do {
            switch event["type"] as? String {
            case "started":
                try engine.running(attempt, session: event["session"] as? String ?? "", reported: event["reported"] as? String,
                                   version: event["version"] as? String)
            case "limit":
                let changed = try engine.observe(account: row["account"]?.text ?? "", windows: event["windows"] as? [[String: Any]] ?? [],
                                                 source: event["source"] as? String ?? "agent")
                if !changed.isEmpty { journalActivity(.limitChanged) }
            case "approval":
                let launch = readJSON(dir.appending(path: "launch.json")) ?? [:]
                let policy = Policy(launch["policy"] as? [String: Any] ?? [:])
                let request = "\(event["request"] ?? "")"
                _ = try engine.escalate(job: row["job"]?.text, attempt: attempt, session: nil, kind: "approval",
                                        detail: ["method": event["method"] ?? "", "request": event["request"] ?? "", "detail": event["detail"] ?? [:]],
                                        scope: launch["scope"] as? String ?? "", expires: engine.now + policy.approvalWait,
                                        onExpiry: policy.onExpiry, id: "esc-\(attempt)-\(request)")
                journalActivity(.escalationRaised, level: .warning)
            case "transcript":
                try (event["path"] as? String ?? "").write(to: dir.appending(path: "vendor-transcript.txt"), atomically: true, encoding: .utf8)
            case "turn":
                archive(dir)
            case "exit":
                finalize(engine, attempt, event)
            case "error", "note", "account", "answered":
                try engine.journal("attempt.\(event["type"] as? String ?? "note")", .internal, attempt, event)
            default: break
            }
        } catch {
            _ = try? engine.journal("error", .internal, attempt, ["error": "\(error)", "event": event])
        }
    }

    /// Copies the agent's own transcript into the evidence store and records its hash.
    func archive(_ dir: URL) {
        guard let source = try? String(contentsOf: dir.appending(path: "vendor-transcript.txt"), encoding: .utf8),
              let data = FileManager.default.contents(atPath: source) else { return }
        try? data.write(to: dir.appending(path: "transcript.jsonl"), options: .atomic)
        let hash = Keys.hash(data)
        try? writeJSON(["source": source, "sha256": hash, "bytes": data.count, "at": Date().timeIntervalSince1970], dir.appending(path: "transcript.json"))
    }

    func finalize(_ engine: Engine, _ attempt: String, _ exit: [String: Any]) {
        guard let row = try? engine.attempt(attempt), AttemptState(rawValue: row["state"]?.text ?? "")?.live == true else { return }
        let dir = folder(engine.context, attempt: attempt)
        archive(dir)
        let launch = readJSON(dir.appending(path: "launch.json")) ?? [:]
        let effects = self.effects(dir, path: row["environment_path"]?.text ?? "", base: row["base_commit"]?.text,
                                   environment: launch["environment"] as? String ?? "worktree", before: launch["before"] as? String ?? "")
        let outcome = AttemptState(rawValue: exit["outcome"] as? String ?? "") ?? .failed
        try? engine.finish(attempt, outcome, error: exit["error"] as? String, effects: effects, evidence: dir.path)
        unwatch(attempt)
        writeRecord(engine, attempt)
        let level: Severity = outcome == .succeeded ? .info : outcome == .cancelled ? .info : .warning
        journalActivity(.jobEnded, level: level, reason: outcome == .succeeded || outcome == .cancelled ? .none : .failed)
        tick()
    }

    func runnerExited(_ engine: Engine, _ attempt: String) {
        follow(engine, attempt)
        guard let row = try? engine.attempt(attempt), AttemptState(rawValue: row["state"]?.text ?? "")?.live == true else { unwatch(attempt); return }
        let dir = folder(engine.context, attempt: attempt)
        if let exit = readJSON(dir.appending(path: "exit.json")) {
            finalize(engine, attempt, exit)
            return
        }
        lost(engine, attempt, "the runner exited without an exit record")
    }

    /// A dead runner without an exit record: lost, with uncertain effects. Its agent may survive it.
    func lost(_ engine: Engine, _ attempt: String, _ reason: String) {
        let dir = folder(engine.context, attempt: attempt)
        let marker = readJSON(dir.appending(path: "marker.json"))
        let child = (marker?["child"] as? NSNumber).map { pid_t($0.int32Value) }
        let survivor = child.flatMap { System.alive($0, start: (marker?["childStart"] as? NSNumber)?.doubleValue) ? $0 : nil }
        archive(dir)
        let row = try? engine.attempt(attempt)
        let launch = readJSON(dir.appending(path: "launch.json")) ?? [:]
        let effects = self.effects(dir, path: row?["environment_path"]?.text ?? "", base: row?["base_commit"]?.text,
                                   environment: launch["environment"] as? String ?? "worktree", before: launch["before"] as? String ?? "")
        try? engine.finish(attempt, .lost, error: reason, effects: effects, evidence: dir.path, uncertain: true, survivor: survivor)
        unwatch(attempt)
        writeRecord(engine, attempt)
        journalActivity(.jobEnded, level: .warning, reason: .lost)
    }

    // MARK: Adoption

    /// After halcyond restarts, places every unfinished attempt (D57 recovery table).
    func adopt(_ engine: Engine) throws {
        for row in try engine.ledger.rows("SELECT * FROM attempts WHERE state IN ('admitted','starting','running')") {
            guard let id = row["id"]?.text else { continue }
            let dir = folder(engine.context, attempt: id)
            let marker = readJSON(dir.appending(path: "marker.json"))
            let pid = (marker?["pid"] as? NSNumber).map { pid_t($0.int32Value) }
            if let marker, marker["nonce"] as? String == row["nonce"]?.text, let pid {
                if System.alive(pid, start: (marker["start"] as? NSNumber)?.doubleValue) {
                    try engine.journal("attempt.adopted", .internal, id, ["pid": Int(pid)])
                    watch(engine, id, pid: pid)
                } else {
                    runnerExited(engine, id)
                }
            } else if let recorded = row["pid"]?.int {
                // A runner but no marker: it may have run briefly. Wait, then stop it.
                let runner = pid_t(recorded), start = row["pid_start"]?.real
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                    MainActor.assumeIsolated {
                        if let marker = readJSON(dir.appending(path: "marker.json")), marker["nonce"] as? String == row["nonce"]?.text,
                           System.alive(runner, start: start) {
                            self.watch(engine, id, pid: runner)
                            return
                        }
                        if System.alive(runner, start: start) { kill(runner, SIGKILL) }
                        self.lost(engine, id, "the runner started but never wrote its marker")
                    }
                }
            } else {
                try engine.finish(id, .launchFailed, error: "halcyond stopped before the runner started")
            }
        }
    }

    /// Hands an answered or expired approval to its runner.
    func deliver(_ engine: Engine, _ row: Row) {
        guard row["kind"]?.text == "approval", let attempt = row["attempt"]?.text, let id = row["id"]?.text else { return }
        let detail = jsonObject(row["detail"]?.text)
        let answer = (try? engine.ledger.row("SELECT answer FROM escalations WHERE id=?", [.text(id)]))??["answer"]?.text ?? "decline"
        let inbox = folder(engine.context, attempt: attempt).appending(path: "inbox")
        try? writeJSON(["request": detail["request"] ?? "", "answer": answer.split(separator: ":").first.map(String.init) ?? "decline"],
                       inbox.appending(path: "\(id).json"))
    }

    // MARK: Effects

    /// What the environment shows: commits, uncommitted changes saved as a patch, and deltas touched.
    func effects(_ dir: URL, path: String, base: String?, environment: String, before: String) -> [String: Any] {
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return ["observed": "environment missing"] }
        let git = { (args: [String]) in (try? System.check(["git"] + args, cwd: path)) ?? "" }
        var out: [String: Any] = ["environment": environment, "path": path,
                                  "branch": git(["rev-parse", "--abbrev-ref", "HEAD"]).trimmingCharacters(in: .whitespacesAndNewlines),
                                  "head": git(["rev-parse", "HEAD"]).trimmingCharacters(in: .whitespacesAndNewlines)]
        if let base {
            out["base"] = base
            out["commits"] = git(["log", "--format=%H %s", "\(base)..HEAD"]).split(separator: "\n").map(String.init)
            out["deltas"] = git(["diff", "--name-only", "\(base)..HEAD", "--", "deltas/"]).split(separator: "\n").map(String.init)
        }
        let status = git(["status", "--porcelain"])
        out["uncommitted"] = status.split(separator: "\n").map(String.init)
        if !before.isEmpty { out["uncommittedBefore"] = before.split(separator: "\n").map(String.init) }
        var patch = git(["diff", "--binary", "HEAD"])
        for file in git(["ls-files", "--others", "--exclude-standard"]).split(separator: "\n") {
            patch += (try? System.run(["git", "diff", "--binary", "--no-index", "/dev/null", String(file)], cwd: path).out) ?? ""
        }
        if !patch.isEmpty {
            try? Data(patch.utf8).write(to: dir.appending(path: "patch.diff"))
            out["patch"] = dir.appending(path: "patch.diff").path
        }
        if environment == "host" { out["outside"] = "effects on the system are the agent's assertions in its transcript and deltas, or unknown" }
        return out
    }

    /// The attempt's records as JSON beside its evidence.
    func writeRecord(_ engine: Engine, _ attempt: String) {
        guard let row = try? engine.attempt(attempt) else { return }
        var record: [String: Any] = [:]
        for (key, value) in row { record[key] = value.json }
        if let job = try? engine.job(row["job"]?.text ?? "") { record["jobRecord"] = job.mapValues(\.json) }
        try? writeJSON(record, folder(engine.context, attempt: attempt).appending(path: "record.json"))
    }
}
