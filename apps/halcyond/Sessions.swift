import Foundation
import HalcyonActivity
import Operations

/// Sessions are execution resources: a terminal on the machine's own tmux server, with or without a job.
extension Daemon {
    var tmuxConf: URL { settings.appending(path: "tmux.conf") }

    func tmux(_ arguments: [String]) throws -> String {
        try writeTmuxConf()
        return try System.check(["tmux", "-L", System.tmuxSocket, "-f", tmuxConf.path] + arguments)
    }

    /// The owner's own tmux settings, then Halcyon's: no environment flows in from attaching clients.
    func writeTmuxConf() throws {
        let text = """
            # Written by halcyond. The owner's settings first, then Halcyon's invariants.
            source-file -q ~/.tmux.conf
            set -g update-environment ""
            set -g set-clipboard on
            set-hook -g session-closed 'run-shell -b "\(halcyond) tmux-closed #{hook_session_name}"'

            """
        if (try? String(contentsOf: tmuxConf, encoding: .utf8)) != text { try text.write(to: tmuxConf, atomically: true, encoding: .utf8) }
    }

    func openSession(_ params: [String: Any], _ principal: Principal) throws -> [String: Any] {
        let (scope, context) = try resolve(params["scope"] as? String)
        let engine = try engine(context)
        try authorize(principal, .open, engine, scope: scope)
        let agent = params["agent"] as? String ?? "claude"
        guard ["claude", "codex", "shell"].contains(agent) else { throw Failure("agent is claude, codex or shell") }
        var account: Account?
        if agent != "shell" {
            let candidates = accounts(context).filter { $0.vendor == agent }
            account = (params["account"] as? String).flatMap { id in candidates.first { $0.id == id } } ?? candidates.first
            guard account != nil else { throw Failure("Context \(context) has no \(agent) account. Add one with `halcyon account add`") }
        }
        let id = newID("ses")
        let dir = try FileManager.default.folder(folder(context, session: id))
        var env: [String: String] = ["PATH": System.path, "HALCYON_SESSION": id, "HALCYON_SCOPE": scope]
        for (key, value) in account?.variables(expanding: home.path) ?? [:] { env[key] = value }
        let (policy, _) = try engine.policy(scope: scope)
        for (key, value) in routes(context, names: policy.routes) { env[key] = value }
        var command: [String]
        switch agent {
        case "claude":
            guard let claude = System.which("claude") else { throw Failure("claude is not installed") }
            let hook = "\(halcyond) hook \(id)"
            let entry: [[String: Any]] = [["hooks": [["type": "command", "command": hook]]]]
            try writeJSON(["hooks": ["SessionStart": entry, "UserPromptSubmit": entry, "Notification": entry, "Stop": entry,
                                     "StopFailure": entry, "SessionEnd": entry],
                           "statusLine": ["type": "command", "command": "\(halcyond) statusline \(id)"]],
                          dir.appending(path: "settings.json"))
            command = [claude, "--settings", dir.appending(path: "settings.json").path]
            if let mode = policy.claudeMode, mode != "default" { command += ["--permission-mode", mode] }
        case "codex":
            guard let codex = System.which("codex") else { throw Failure("codex is not installed") }
            command = [codex]
        default:
            command = [ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh", "-l"]
        }
        let flags = env.sorted { $0.key < $1.key }.flatMap { ["-e", "\($0.key)=\($0.value)"] }
        _ = try tmux(["new-session", "-d", "-s", id, "-c", scope] + flags + ["--"] + command)
        try engine.ledger.run("""
            INSERT INTO sessions(id,scope,account,agent,tmux,state,started_at,principal) VALUES(?,?,?,?,?,?,?,?)
            """, [.text(id), .text(scope), account.map { .text($0.id) } ?? .null, .text(agent), .text(id), .text("live"),
                  .real(engine.now), .text(principal.id)])
        try engine.journal("session.opened", principal, id, ["scope": scope, "agent": agent, "account": account?.id ?? NSNull(),
                                                             "harnessMode": policy.claudeMode ?? "default", "routes": policy.routes])
        return ["receipt": Receipt.verified.rawValue, "session": id, "context": context,
                "attach": ["tmux", "-L", System.tmuxSocket, "attach-session", "-t", "=\(id)"]]
    }

    func sessions(_ params: [String: Any]) -> [[String: Any]] {
        sweepSessions()
        var out: [[String: Any]] = []
        let all = params["all"] as? Bool ?? false
        let attached = attachedSessions()
        for engine in allEngines() {
            let rows = (try? engine.ledger.rows("SELECT * FROM sessions \(all ? "" : "WHERE state='live'") ORDER BY started_at DESC LIMIT 200")) ?? []
            for row in rows {
                var item = row.mapValues(\.json)
                item["context"] = engine.context
                item["attached"] = attached[row["id"]?.text ?? ""] ?? false
                item["waiting"] = ((try? engine.ledger.row("SELECT count(*) AS n FROM escalations WHERE session=? AND state='open'", [row["id"] ?? .null]))??["n"]?.int ?? 0) > 0
                out.append(item)
            }
        }
        return out
    }

    func attachedSessions() -> [String: Bool] {
        // tmux prints a tab in a format as "_"; session names hold no spaces.
        guard let text = try? tmux(["list-sessions", "-F", "#{session_name} #{session_attached}"]) else { return [:] }
        var out: [String: Bool] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ")
            if parts.count == 2 { out[String(parts[0])] = parts[1] != "0" }
        }
        return out
    }

    /// Sessions whose tmux session is gone have ended.
    func sweepSessions() {
        let live = attachedSessions()
        for engine in allEngines() {
            for row in (try? engine.ledger.rows("SELECT id FROM sessions WHERE state='live'")) ?? [] {
                if let id = row["id"]?.text, live[id] == nil { endSession(engine, id) }
            }
        }
    }

    func endSession(_ engine: Engine, _ id: String) {
        archiveSession(engine, id)
        _ = try? engine.ledger.run("UPDATE sessions SET state='ended', ended_at=? WHERE id=? AND state='live'", [.real(engine.now), .text(id)])
        _ = try? engine.ledger.run("UPDATE escalations SET state='closed' WHERE session=? AND state='open'", [.text(id)])
        _ = try? engine.journal("session.ended", .internal, id)
    }

    func archiveSession(_ engine: Engine, _ id: String) {
        guard let path = (try? engine.ledger.row("SELECT transcript FROM sessions WHERE id=?", [.text(id)]))??["transcript"]?.text else { return }
        let dir = folder(engine.context, session: id)
        try? path.write(to: dir.appending(path: "vendor-transcript.txt"), atomically: true, encoding: .utf8)
        archive(dir)
    }

    func sessionEngine(_ id: String) -> Engine? {
        allEngines().first { ((try? $0.ledger.row("SELECT id FROM sessions WHERE id=?", [.text(id)])) ?? nil) != nil }
    }

    /// Claude hook events for a session: start, prompts, notifications, turns and end.
    func sessionHook(_ params: [String: Any]) throws -> [String: Any] {
        guard let id = params["session"] as? String, let engine = sessionEngine(id) else { throw Failure("unknown session") }
        let event = params["event"] as? [String: Any] ?? [:]
        let name = event["hook_event_name"] as? String ?? ""
        switch name {
        case "SessionStart":
            try engine.ledger.run("UPDATE sessions SET agent_session=?, transcript=? WHERE id=?",
                                  [event["session_id"].map { .text("\($0)") } ?? .null, event["transcript_path"].map { .text("\($0)") } ?? .null, .text(id)])
        case "UserPromptSubmit":
            try engine.ledger.run("UPDATE escalations SET state='answered', answer='input given', answered_by='session' WHERE session=? AND state='open'", [.text(id)])
        case "Notification":
            let attached = attachedSessions()[id] ?? false
            let open = try engine.ledger.row("SELECT id FROM escalations WHERE session=? AND state='open'", [.text(id)])
            if !attached, open == nil {
                let scope = try engine.ledger.row("SELECT scope FROM sessions WHERE id=?", [.text(id)])?["scope"]?.text ?? ""
                _ = try engine.escalate(job: nil, attempt: nil, session: id, kind: "session-waiting",
                                        detail: ["message": event["message"] ?? "waiting for input"], scope: scope, expires: nil)
                journalActivity(.escalationRaised, level: .warning)
            }
        case "Stop":
            archiveSession(engine, id)
        case "StopFailure":
            try engine.journal("session.stop-failure", .internal, id, ["event": event])
        case "SessionEnd":
            archiveSession(engine, id)
        default: break
        }
        try engine.journal("session.hook", .internal, id, ["event": name])
        return ["receipt": Receipt.verified.rawValue]
    }

    /// Claude's statusline input carries the account's rate limits.
    func sessionStatus(_ params: [String: Any]) throws -> [String: Any] {
        guard let id = params["session"] as? String, let engine = sessionEngine(id),
              let account = (try engine.ledger.row("SELECT account FROM sessions WHERE id=?", [.text(id)]))?["account"]?.text else { return [:] }
        let windows = ClaudeStream.statusline(params["input"] as? [String: Any] ?? [:])
        if !windows.isEmpty, !(try engine.observe(account: account, windows: windows, source: "claude statusline")).isEmpty {
            journalActivity(.limitChanged)
        }
        return ["receipt": Receipt.verified.rawValue]
    }
}
