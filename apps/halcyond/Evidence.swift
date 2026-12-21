import Foundation
import Operations
import Scopes

extension Daemon {
    // MARK: Bundles

    /// A self-contained folder a fresh agent can reconstruct the work from: bundle.md, the records as JSON,
    /// the transcripts and the patches. It stays on this machine.
    func bundle(_ params: [String: Any]) throws -> [String: Any] {
        var jobs: [(Engine, String)] = [], sessions: [(Engine, String)] = []
        for engine in allEngines() {
            if let job = params["job"] as? String, try engine.job(job) != nil { jobs.append((engine, job)) }
            if let attempt = params["attempt"] as? String, let job = try engine.attempt(attempt)?["job"]?.text { jobs.append((engine, job)) }
            if let session = params["session"] as? String,
               try engine.ledger.row("SELECT id FROM sessions WHERE id=?", [.text(session)]) != nil { sessions.append((engine, session)) }
            if let since = (params["since"] as? NSNumber)?.doubleValue {
                jobs += try engine.ledger.rows("SELECT id FROM jobs WHERE created_at>=? ORDER BY created_at", [.real(since)]).compactMap { $0["id"]?.text }.map { (engine, $0) }
                sessions += try engine.ledger.rows("SELECT id FROM sessions WHERE started_at>=? ORDER BY started_at", [.real(since)]).compactMap { $0["id"]?.text }.map { (engine, $0) }
            }
        }
        guard !jobs.isEmpty || !sessions.isEmpty else { throw Failure("nothing matches") }
        let stamp = ScopeTemplates.stamp(Date())
        let name = (params["job"] ?? params["attempt"] ?? params["session"]).map { "\($0)" } ?? "since"
        let out = try FileManager.default.folder(settings.appending(path: "bundles/\(name)-\(stamp)"))
        var text = "# Evidence bundle · \(name)\n\nRendered by halcyond \(Self.version) on \(machine.hostname) at \(stamp), from records only. "
            + "Direct observations, agent assertions and unknowns are kept apart.\n"
        var records: [String: Any] = [:]
        for (engine, job) in jobs {
            let (section, record) = try renderJob(engine, job, into: out)
            text += section
            records[job] = record
        }
        for (engine, session) in sessions {
            let (section, record) = try renderSession(engine, session, into: out)
            text += section
            records[session] = record
        }
        try text.write(to: out.appending(path: "bundle.md"), atomically: true, encoding: .utf8)
        try writeJSON(records, out.appending(path: "records.json"))
        return ["receipt": Receipt.verified.rawValue, "path": out.path]
    }

    func journalRows(_ engine: Engine, subjects: [String]) throws -> [[String: Any]] {
        guard !subjects.isEmpty else { return [] }
        let marks = Array(repeating: "?", count: subjects.count).joined(separator: ",")
        return try engine.ledger.rows("SELECT * FROM journal WHERE subject IN (\(marks)) ORDER BY seq", subjects.map { .text($0) }).map { row in
            var item = row.mapValues(\.json)
            item["data"] = jsonObject(row["data"]?.text)
            return item
        }
    }

    func renderJob(_ engine: Engine, _ id: String, into out: URL) throws -> (String, [String: Any]) {
        guard let job = try engine.job(id) else { throw Failure("no job \(id)") }
        let attempts = try engine.ledger.rows("SELECT * FROM attempts WHERE job=? ORDER BY number", [.text(id)])
        let escalations = try engine.ledger.rows("SELECT * FROM escalations WHERE job=? ORDER BY created_at", [.text(id)])
        let journal = try journalRows(engine, subjects: [id] + attempts.compactMap { $0["id"]?.text } + escalations.compactMap { $0["id"]?.text })
        let date = { (value: Value?) -> String in
            guard let t = value?.real else { return "—" }
            return ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: t))
        }
        let submitted = journal.first { $0["kind"] as? String == "job.submitted" }
        let principal = (submitted?["data"] as? [String: Any])?["principal"] as? [String: Any] ?? [:]
        var text = """

            ## Job \(id)

            ### What
            - **Scope:** `\(job["scope"]?.text ?? "")` (Context \(engine.context), machine \(machine.hostname))
            - **Executor:** \(job["executor"]?.text ?? "harness") (\(job["agents"]?.text ?? "")); **environment:** \(job["environment"]?.text ?? "")\(job["claims"]?.text.flatMap { $0.isEmpty ? nil : ", claims \($0)" } ?? "")
            - **Outcome:** \(job["state"]?.text ?? "") · \(job["outcome"]?.text ?? "none recorded")
            - **Instruction:**

            ```text
            \(job["instruction"]?.text ?? "")
            ```

            ### Why
            - Requested by `\(job["principal"]?.text ?? "")`, identified by \(job["via"]?.text ?? ""): "\(job["reason"]?.text ?? "")"
            - Origin: \(job["origin"]?.text ?? "")

            ### When
            | Time | Record | Principal | Subject |
            | --- | --- | --- | --- |

            """
        for entry in journal {
            let t = (entry["at"] as? Double).map { ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: $0)) } ?? ""
            text += "| \(t) | \(entry["kind"] ?? "") | \(entry["principal"] ?? "") | \(entry["subject"] ?? "") |\n"
        }
        text += "\n### Authority\n- Submitted by `\(principal["id"] ?? job["principal"]?.text ?? "")` (\(principal["identifiedBy"] ?? "")"
            + "\((principal["delegation"] as? String).map { ", delegation \($0) revision \(principal["revision"] ?? "")" } ?? ""))\n"
        for attempt in attempts {
            let id = attempt["id"]?.text ?? ""
            let dir = folder(engine.context, attempt: id)
            let launch = readJSON(dir.appending(path: "launch.json")) ?? [:]
            let effects = jsonObject(attempt["effects"]?.text)
            text += """
                - Attempt `\(id)`: policy revision \(attempt["policy_revision"]?.int ?? 0), harness mode `\(attempt["harness_mode"]?.text ?? "")`, \
                routed account `\(attempt["account"]?.text ?? "")` (\(launch["kind"] ?? "?")), reported `\(attempt["reported_account"]?.text ?? "unverified")`, \
                credential routes \((launch["routes"] as? [String]).map { $0.isEmpty ? "none" : $0.joined(separator: ", ") } ?? "none")

                """
            _ = effects
        }
        text += "\n### Revision\n"
        for attempt in attempts {
            let launch = readJSON(folder(engine.context, attempt: attempt["id"]?.text ?? "").appending(path: "launch.json")) ?? [:]
            text += "- Attempt `\(attempt["id"]?.text ?? "")`: base `\(attempt["base_commit"]?.text ?? "unknown")` in `\(attempt["environment_path"]?.text ?? "")`, "
                + "\(attempt["vendor"]?.text ?? "") \(attempt["harness_version"]?.text ?? "version unknown"), halcyond \(launch["halcyond"] ?? "?"), "
                + "admitted \(date(attempt["admitted_at"])), ended \(date(attempt["ended_at"]))\n"
        }
        text += "\n### Effects\n"
        var record: [String: Any] = ["job": job.mapValues(\.json), "attempts": [], "escalations": escalations.map { $0.mapValues(\.json) }, "journal": journal]
        var attemptRecords: [[String: Any]] = []
        for attempt in attempts {
            let id = attempt["id"]?.text ?? ""
            let effects = jsonObject(attempt["effects"]?.text)
            let commits = effects["commits"] as? [String] ?? []
            text += "- Attempt `\(id)` ended **\(attempt["state"]?.text ?? "")**\(attempt["error"]?.text.map { ": \($0)" } ?? "")\(effects["uncertain"] as? Bool == true ? " — **effects uncertain**" : "")\n"
            text += "  - Observed commits: \(commits.isEmpty ? "none" : commits.map { "`\($0)`" }.joined(separator: ", "))\n"
            text += "  - Observed uncommitted changes: \((effects["uncommitted"] as? [String]).map { $0.isEmpty ? "none" : "\($0.count) paths, saved in the patch" } ?? "unknown")\n"
            if let deltas = effects["deltas"] as? [String], !deltas.isEmpty { text += "  - Deltas: \(deltas.joined(separator: ", "))\n" }
            text += "  - Outside the environment: \(effects["outside"] as? String ?? "not observed; see the transcript for the agent's assertions")\n"
            let source = folder(engine.context, attempt: id)
            let target = out.appending(path: "attempts/\(id)")
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: source.path) {
                try? FileManager.default.copyItem(at: source, to: target)
                try? FileManager.default.removeItem(at: target.appending(path: "inbox"))
            }
            var item = attempt.mapValues(\.json)
            item["effects"] = effects
            attemptRecords.append(item)
        }
        record["attempts"] = attemptRecords
        text += "\n### Recovery\n"
        for attempt in attempts {
            let effects = jsonObject(attempt["effects"]?.text)
            text += "- Attempt `\(attempt["id"]?.text ?? "")`: base `\(effects["base"] ?? attempt["base_commit"]?.text ?? "unknown")`, branch `\(effects["branch"] ?? "unknown")`, "
                + "patch \(effects["patch"] != nil ? "`attempts/\(attempt["id"]?.text ?? "")/patch.diff`" : "none")"
                + ". Rollback: reset the branch to the base, or apply the delta's rollback if the agent wrote one.\n"
        }
        if !escalations.isEmpty {
            text += "\n### Escalations\n"
            for row in escalations {
                text += "- `\(row["id"]?.text ?? "")` \(row["kind"]?.text ?? ""): \(row["state"]?.text ?? "")\(row["answer"]?.text.map { ", answered \($0) by \(row["answered_by"]?.text ?? "")" } ?? "")\n"
            }
        }
        text += "\nThe transcripts in `attempts/<attempt>/` are kept as is: `stream.ndjson` is the harness output, `transcript.jsonl` the agent's own transcript.\n"
        return (text, record)
    }

    func renderSession(_ engine: Engine, _ id: String, into out: URL) throws -> (String, [String: Any]) {
        guard let row = try engine.ledger.row("SELECT * FROM sessions WHERE id=?", [.text(id)]) else { throw Failure("no session \(id)") }
        let journal = try journalRows(engine, subjects: [id])
        let source = folder(engine.context, session: id)
        let target = out.appending(path: "sessions/\(id)")
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.copyItem(at: source, to: target)
        let text = """

            ## Session \(id)

            - **Scope:** `\(row["scope"]?.text ?? "")`; **agent:** \(row["agent"]?.text ?? ""); **account:** `\(row["account"]?.text ?? "none")`\(row["host"]?.text.map { "; **host:** `\($0)`" } ?? "")
            - **Opened by:** `\(row["principal"]?.text ?? "")`; **state:** \(row["state"]?.text ?? ""); **agent session:** `\(row["agent_session"]?.text ?? "unknown")`
            - **Transcript:** \(FileManager.default.fileExists(atPath: target.appending(path: "transcript.jsonl").path) ? "`sessions/\(id)/transcript.jsonl`" : "not archived")
            - **Records:** \(journal.count) journal entries in records.json

            """
        return (text, ["session": row.mapValues(\.json), "journal": journal])
    }

    // MARK: Snapshots

    /// A consistent copy of the ledgers, the evidence store and the settings, without secrets.
    func snapshot(to path: String?) throws -> [String: Any] {
        let stamp = ScopeTemplates.stamp(Date())
        let out = try FileManager.default.folder(path.map { URL(filePath: $0, directoryHint: .isDirectory).appending(path: "halcyon-\(machine.hostname)-\(stamp)") }
                                                 ?? settings.appending(path: "snapshots/\(stamp)"))
        let ledgers = try FileManager.default.folder(out.appending(path: "ledgers"))
        var generations: [String: Any] = [:]
        for engine in allEngines() {
            try engine.ledger.backup(to: ledgers.appending(path: "\(engine.context).sqlite"))
            generations[engine.context] = engine.generation
        }
        let evidence = settings.appending(path: "evidence")
        if FileManager.default.fileExists(atPath: evidence.path) { try FileManager.default.copyItem(at: evidence, to: out.appending(path: "evidence")) }
        let copy = try FileManager.default.folder(out.appending(path: "settings/contexts"))
        for name in (try? FileManager.default.contentsOfDirectory(atPath: settings.appending(path: "contexts").path)) ?? [] where name.hasSuffix(".json") {
            try FileManager.default.copyItem(at: settings.appending(path: "contexts/\(name)"), to: copy.appending(path: name))
        }
        if FileManager.default.fileExists(atPath: settings.appending(path: "machine.json").path) {
            try FileManager.default.copyItem(at: settings.appending(path: "machine.json"), to: out.appending(path: "settings/machine.json"))
        }
        try writeJSON(["machine": machine.hostname, "generations": generations, "at": Date().timeIntervalSince1970, "halcyond": Self.version],
                      out.appending(path: "manifest.json"))
        for engine in allEngines() { try engine.journal("snapshot", .owner, out.path) }
        return ["receipt": Receipt.verified.rawValue, "path": out.path]
    }

    /// Daily: drop transcripts and patches past retention, keep records; take scheduled snapshots.
    func housekeeping() {
        let cutoff = Date().timeIntervalSince1970 - Defaults.retention
        for engine in allEngines() {
            for row in (try? engine.ledger.rows("SELECT id FROM attempts WHERE ended_at IS NOT NULL AND ended_at<?", [.real(cutoff)])) ?? [] {
                let dir = folder(engine.context, attempt: row["id"]?.text ?? "")
                for name in ["stream.ndjson", "transcript.jsonl", "patch.diff"] { try? FileManager.default.removeItem(at: dir.appending(path: name)) }
            }
        }
        let config = readJSON(settings.appending(path: "machine.json"))?["snapshots"] as? [String: Any]
        if let folder = config?["folder"] as? String, let hours = (config?["everyHours"] as? NSNumber)?.doubleValue {
            let marker = settings.appending(path: "last-snapshot")
            let last = (try? String(contentsOf: marker, encoding: .utf8)).flatMap { Double($0) } ?? 0
            if Date().timeIntervalSince1970 - last >= hours * 3600 {
                let path = folder.hasPrefix("~/") ? home.path + folder.dropFirst(1) : folder
                if (try? snapshot(to: path)) != nil { try? String(Date().timeIntervalSince1970).write(to: marker, atomically: true, encoding: .utf8) }
            }
        }
    }

    // MARK: Status

    func status() throws -> [String: Any] {
        var contexts: [String: Any] = [:], runners: [[String: Any]] = [], recent: [[String: Any]] = [], limits: [[String: Any]] = [], errors: [[String: Any]] = []
        let now = Date().timeIntervalSince1970
        for engine in allEngines() {
            let seq = try engine.ledger.row("SELECT max(seq) AS n FROM journal")?["n"]?.int ?? 0
            contexts[engine.context] = ["generation": engine.generation, "epoch": engine.epoch, "journal": seq, "readOnly": engine.readOnly,
                                        "accounts": accounts(engine.context).map { ["id": $0.id, "vendor": $0.vendor, "kind": $0.kind, "background": $0.background] }]
            for row in try engine.ledger.rows("SELECT id, state, pid, account FROM attempts WHERE state IN ('admitted','starting','running')") {
                var item = row.mapValues(\.json)
                item["context"] = engine.context
                runners.append(item)
            }
            for row in try engine.ledger.rows("SELECT * FROM journal WHERE principal<>'halcyond' ORDER BY seq DESC LIMIT 10") {
                recent.append(["context": engine.context, "at": row["at"]?.json ?? 0, "kind": row["kind"]?.json ?? "", "principal": row["principal"]?.json ?? "",
                               "subject": row["subject"]?.json ?? ""])
            }
            for row in try engine.ledger.rows("SELECT * FROM capacity ORDER BY account, window") {
                var item = row.mapValues(\.json)
                item["age"] = Int(now - (row["observed_at"]?.real ?? now))
                item["stale"] = now - (row["observed_at"]?.real ?? 0) > Defaults.staleAfter
                item["context"] = engine.context
                limits.append(item)
            }
            for row in try engine.ledger.rows("SELECT * FROM journal WHERE kind IN ('error','denied') OR (kind='attempt.ended' AND data LIKE '%\"error\":\"%') ORDER BY seq DESC LIMIT 5") {
                errors.append(["context": engine.context, "at": row["at"]?.json ?? 0, "kind": row["kind"]?.json ?? "", "subject": row["subject"]?.json ?? "",
                               "data": jsonObject(row["data"]?.text)])
            }
        }
        return ["version": Self.version, "protocol": Wire.version, "machine": machine.hostname, "pid": Int(getpid()), "contexts": contexts,
                "runners": runners, "recent": recent.sorted { ($0["at"] as? Double ?? 0) > ($1["at"] as? Double ?? 0) }.prefix(10).map { $0 },
                "limits": limits, "errors": errors, "sessions": sessions([:]).count]
    }
}

/// `halcyond restore <snapshot>`: with halcyond stopped. Same machine: the generation goes up and unfinished
/// attempts become lost. Another machine: the history is imported read-only.
@MainActor
func restore(_ path: String) throws {
    let daemon = try Daemon()
    if (try? WireClient(socket: Wire.socket(daemon.settings), timeout: 2)) != nil { throw Failure("stop halcyond first") }
    let source = URL(filePath: path, directoryHint: .isDirectory)
    guard let manifest = readJSON(source.appending(path: "manifest.json")) else { throw Failure("\(path) is not a halcyond snapshot") }
    let same = manifest["machine"] as? String == daemon.machine.hostname
    let fm = FileManager.default
    let ledgers = try fm.folder(daemon.settings.appending(path: "ledgers"))
    let aside = try fm.folder(ledgers.appending(path: "replaced-\(ScopeTemplates.stamp(Date()))-\(getpid())"))
    for name in try fm.contentsOfDirectory(atPath: source.appending(path: "ledgers").path) where name.hasSuffix(".sqlite") {
        let target = ledgers.appending(path: name)
        for suffix in ["", "-wal", "-shm"] where fm.fileExists(atPath: target.path + suffix) {
            try fm.moveItem(atPath: target.path + suffix, toPath: aside.appending(path: name + suffix).path)
        }
        try fm.copyItem(at: source.appending(path: "ledgers/\(name)"), to: target)
        let context = String(name.dropLast(7))
        if !same {
            let ledger = try Ledger(path: target)
            try ledger.setMeta("readonly", "1")
        }
        let engine = try Engine(ledger: try Ledger(path: target), context: context, machine: daemon.machine.hostname)
        try engine.restored(sameMachine: same)
        print("Restored \(context): generation \(engine.generation)\(same ? "" : ", read-only history from \(manifest["machine"] ?? "another machine")")")
    }
    let evidence = source.appending(path: "evidence")
    if let enumerator = fm.enumerator(at: evidence, includingPropertiesForKeys: nil) {
        for case let file as URL in enumerator {
            let relative = String(file.path.dropFirst(evidence.path.count))
            let target = daemon.settings.appending(path: "evidence" + relative)
            if !fm.fileExists(atPath: target.path) {
                try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.copyItem(at: file, to: target)
            }
        }
    }
    print("Replaced ledgers kept in \(aside.path)")
}
