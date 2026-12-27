import Foundation
#if os(macOS)
import HalcyonActivity
#endif
import Operations
import Scopes

/// Sessions are execution resources: a terminal on the machine's own tmux server, with or without a job.
/// Each one is a tmux window, shown as a tab. The tabs of a scope share one tmux session, so they detach and return together.
extension Daemon {
    struct Tab {
        let window, group: String
        /// Some attached terminal shows this tab now.
        var seen: Bool
    }

    var cli: String { URL(filePath: halcyond).deletingLastPathComponent().appending(path: "halcyon").path }

    var tmuxConf: URL { settings.appending(path: "tmux.conf") }

    func tmux(_ arguments: [String]) throws -> String {
        try writeTmuxConf()
        return try System.check(["tmux", "-u", "-L", System.tmuxSocket, "-f", tmuxConf.path] + arguments)
    }

    /// Defaults an agent's terminal needs, the owner's own tmux settings, then Halcyon's: no environment flows in from
    /// attaching clients. A running server rereads the file when it changes.
    func writeTmuxConf() throws {
        let text = """
            # Written by halcyond. Defaults for agent sessions, the owner's settings, then Halcyon's invariants.
            set -g mouse on
            set -g history-limit 50000
            set -g focus-events on
            set -g allow-passthrough on
            set -s extended-keys on
            set -s terminal-features[100] "xterm*:extkeys"
            set -g base-index 1
            set -g renumber-windows on
            setw -g automatic-rename off
            setw -g allow-rename off
            source-file -q ~/.tmux.conf
            # The bar matches the screen `hal` shows. Both use the terminal's 16 colours, which hal sets to the desktop theme.
            set -g status on
            set -g status-position top
            set -g status-justify left
            set -g status-style "bg=default,fg=white"
            set -g status-left " #[bold]#{@label} #[nobold]#[fg=brightblack]│ "
            set -g status-left-length 60
            setw -g window-status-separator ""
            setw -g window-status-style "default"
            setw -g window-status-current-style "default"
            setw -g window-status-format " #{window_index} #{window_name} #{?@waiting,#[fg=yellow]● ,}"
            setw -g window-status-current-format "#[fg=blue]#[reverse]#[bold] #{window_index} #{window_name} "
            set -g status-right "#{?@waits,#[fg=yellow]● #{@waits}   ,}#[fg=brightblack]#{?@prefix,#{@prefix},#{prefix}}  n new  e deltas  d home "
            set -g status-right-length 80
            set -g pane-border-style "fg=brightblack"
            set -g pane-active-border-style "fg=blue"
            set -g message-style "bg=black,fg=brightwhite"
            set -g mode-style "bg=blue,fg=black"
            set -g set-titles on
            set -g set-titles-string "#{@label}"
            bind n display-popup -EE -w 90% -h 60% -b rounded -S "fg=blue" -T " new tab " "'\(cli)' open --tab"
            bind c display-popup -EE -w 90% -h 60% -b rounded -S "fg=blue" -T " new tab " "'\(cli)' open --tab"
            bind e display-popup -EE -w 90% -h 80% -b rounded -S "fg=blue" -T " deltas " "'\(cli)' open --tab --deltas"
            set -g update-environment ""
            set -g set-clipboard on
            set-hook -g session-closed 'run-shell -b "\(halcyond) tmux-closed"'
            set-hook -g window-unlinked 'run-shell -b "\(halcyond) tmux-closed"'

            """
        guard (try? String(contentsOf: tmuxConf, encoding: .utf8)) != text else { return }
        // The first thing an install writes, before anything else has made this folder.
        _ = try FileManager.default.folder(settings)
        try text.write(to: tmuxConf, atomically: true, encoding: .utf8)
        _ = try? System.run(["tmux", "-L", System.tmuxSocket, "source-file", tmuxConf.path])
    }

    func openSession(_ params: [String: Any], _ principal: Principal) throws -> [String: Any] {
        let (scope, context) = try resolve(params["scope"] as? String)
        let engine = try engine(context)
        try authorize(principal, .open, engine, scope: scope)
        let named = params["account"] as? String
        let agent = try params["agent"] as? String ?? named.map { id in
            guard let match = accounts(context).first(where: { $0.id == id }) else { throw Failure("Context \(context) has no account \(id)") }
            return match.vendor
        } ?? "claude"
        guard ["claude", "codex", "shell", "ssh", Picker.deltas].contains(agent) else { throw Failure("agent is claude, codex, shell, ssh or deltas") }
        var account: Account?, host: String?, file: String?
        if agent == "ssh" {
            // This is the owner's own connection, with the owner's SSH agent.
            guard principal.isOwner else { throw Failure("denied: only the owner opens SSH sessions") }
            guard let name = params["host"] as? String, Picker.host(name) else { throw Failure("give an SSH host, such as box or me@box") }
            host = name
        } else if agent == Picker.deltas {
            file = params["file"] as? String
            guard ScopeDiscovery.inventory(URL(filePath: scope, directoryHint: .isDirectory)).contains(where: { $0.file == file }) else {
                throw Failure("give one of the scope's deltas as the file")
            }
        } else if agent != "shell" {
            let candidates = accounts(context).filter { $0.vendor == agent }
            account = candidates.first { named == nil || $0.id == named }
            guard account != nil else {
                throw Failure("Context \(context) has no \(agent) account\(named.map { " \($0)" } ?? ""). See `halcyon account list`")
            }
        }
        let id = newID("ses")
        let dir = try FileManager.default.folder(folder(context, session: id))
        // Only this tab gets these. The tmux session's environment reaches every later tab, and would carry an account along.
        var env = ["HALCYON_SESSION": id, "HALCYON_SCOPE": scope, "PATH": System.path]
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
        case "ssh":
            guard let ssh = machine.ssh ?? System.which("ssh") else { throw Failure("ssh is not installed") }
            env["SSH_AUTH_SOCK"] = ProcessInfo.processInfo.environment["SSH_AUTH_SOCK"]
            // 255 is ssh's own failure; the remote shell's last status is not. A dropped connection can leave a full-screen
            // program's mode and mouse reporting on, so those are turned off first.
            command = ["/bin/sh", "-c", #"""
                while "$1" -- "$0"; [ $? -eq 255 ]; do
                    printf '\033[?1049l\033[?1000l\033[?1002l\033[?1003l\033[?1006l\033[?2004l\033[?25h\033[m\nDisconnected from %s. Enter reconnects, Ctrl-C closes this tab. ' "$0"
                    read -r _ || exit
                done
                """#, host ?? "", ssh]
        case Picker.deltas:
            guard let nvim = System.which("nvim") else { throw Failure("nvim is not installed") }
            command = [nvim, file ?? ""]
        default:
            command = [System.base["SHELL"] ?? "/bin/sh", "-l"]
        }
        let name = account?.id ?? host ?? agent, title = ScopeName.of(URL(filePath: scope))
        let run = ["-n", name, "-c", scope, "--", "/usr/bin/env"] + env.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" } + command
        let create = ["-d", "-P", "-F", "#{window_id}"]
        var group = "", window = ""
        let groups = (try? tmux(["list-windows", "-a", "-F", "#{session_name} #{@scope}"]))?.split(separator: "\n").map { $0.split(separator: " ", maxSplits: 1) } ?? []
        if let existing = groups.first(where: { $0.count == 2 && $0[1] == scope }) {
            group = String(existing[0])
            window = try tmux(["new-window"] + create + ["-t", "=\(group):"] + run)
        } else {
            group = String(title.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
            if groups.contains(where: { $0.first.map(String.init) == group }) { group += "-" + id.suffix(4) }
            window = try tmux(["new-session"] + create + ["-s", group] + System.base.sorted { $0.key < $1.key }.flatMap { ["-e", "\($0.key)=\($0.value)"] } + run)
        }
        window = window.trimmingCharacters(in: .whitespacesAndNewlines)
        #if os(Linux)
        let label = "\(title) · \(context) · \(machine.hostname)"
        #else
        let label = "\(title) · \(context)"
        #endif
        // The tab says where it is, and its name whose account it uses. tmux doesn't expand formats inside these values.
        for (key, value) in ["@halcyon": id, "@scope": scope, "@label": label] {
            _ = try? tmux(["set-option", "-w", "-t", window, key, value])
        }
        try engine.ledger.run("""
            INSERT INTO sessions(id,scope,account,agent,tmux,state,started_at,principal,host) VALUES(?,?,?,?,?,?,?,?,?)
            """, [.text(id), .text(scope), account.map { .text($0.id) } ?? .null, .text(agent), .text(group), .text("live"),
                  .real(engine.now), .text(principal.id), host.map { .text($0) } ?? .null])
        try engine.journal("session.opened", principal, id, ["scope": scope, "agent": agent, "account": account?.id ?? NSNull(), "host": host ?? NSNull(),
                                                             "harnessMode": policy.claudeMode ?? "default", "routes": policy.routes])
        return ["receipt": Receipt.verified.rawValue, "session": id, "context": context, "tmux": group, "window": window]
    }

    func sessions(_ params: [String: Any]) -> [[String: Any]] {
        sweepSessions()
        var out: [[String: Any]] = []
        let all = params["all"] as? Bool ?? false
        let tabs = tabs()
        for engine in allEngines() {
            let rows = (try? engine.ledger.rows("SELECT * FROM sessions \(all ? "" : "WHERE state='live'") ORDER BY started_at DESC LIMIT 200")) ?? []
            for row in rows {
                var item = row.mapValues(\.json)
                let tab = tabs[row["id"]?.text ?? ""]
                item["context"] = engine.context
                item["attached"] = tab?.seen ?? false
                item["window"] = tab?.window ?? NSNull()
                if let tab { item["tmux"] = tab.group }
                item["waiting"] = ((try? engine.ledger.row("SELECT count(*) AS n FROM escalations WHERE session=? AND state='open'", [row["id"] ?? .null]))??["n"]?.int ?? 0) > 0
                out.append(item)
            }
        }
        return out
    }

    /// Every live tab by its session ID. Two terminals on one scope list the same tab twice.
    func tabs() -> [String: Tab] {
        // tmux prints a tab character in a format as "_"; none of these fields hold spaces.
        guard let text = try? tmux(["list-windows", "-a", "-F", "#{window_id} #{session_name} #{&&:#{window_active},#{session_attached}} #{@halcyon}"]) else { return [:] }
        var out: [String: Tab] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ").map(String.init)
            guard parts.count == 4 else { continue }
            out[parts[3], default: Tab(window: parts[0], group: parts[1], seen: false)].seen = out[parts[3]]?.seen == true || parts[2] == "1"
        }
        return out
    }

    /// Marks the tabs that wait for the owner, and names their scopes in every tab's bar.
    func markWaiting() {
        let waiting = Set(allEngines().flatMap { (try? $0.ledger.rows("SELECT session FROM escalations WHERE session IS NOT NULL AND state='open'")) ?? [] }
            .compactMap { $0["session"]?.text })
        guard let text = try? tmux(["list-windows", "-a", "-F", "#{window_id} #{@halcyon} #{@scope}"]) else { return }
        let tabs = text.split(separator: "\n").map { $0.split(separator: " ", maxSplits: 2).map(String.init) }.filter { $0.count == 3 }
        let names = Set(tabs.filter { waiting.contains($0[1]) }.map { ScopeName.of(URL(filePath: $0[2])) }).sorted()
        let marks = tabs.flatMap { ["set-option", "-w", "-t", $0[0], "@waiting", waiting.contains($0[1]) ? "1" : "", ";"] }
        _ = try? tmux(marks + ["set-option", "-g", "@waits", names.joined(separator: ", ")])
    }

    /// Sessions whose tab is gone have ended.
    func sweepSessions() {
        let live = tabs()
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
        markWaiting()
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
            markWaiting()
        case "Notification":
            let attached = tabs()[id]?.seen ?? false
            let open = try engine.ledger.row("SELECT id FROM escalations WHERE session=? AND state='open'", [.text(id)])
            if !attached, open == nil {
                let scope = try engine.ledger.row("SELECT scope FROM sessions WHERE id=?", [.text(id)])?["scope"]?.text ?? ""
                _ = try engine.escalate(job: nil, attempt: nil, session: id, kind: "session-waiting",
                                        detail: ["message": event["message"] ?? "waiting for input"], scope: scope, expires: nil)
                journalActivity(.escalationRaised, level: .warning)
                markWaiting()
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
