import Foundation
import Operations
import ProcessLaunch
import Scopes

// Operations commands: jobs, sessions, escalations, responsibilities, policy, delegations, capacity,
// accounts, evidence and snapshots, all through this machine's halcyond.

let operationsUsage = """
           halcyon status [--json]
           halcyon run <scope> --prompt <text> [--agent claude|codex|claude,codex] [--env worktree|checkout|host]
                       [--claim <name>]... [--model <m>] [--deadline <2h>] [--after <10m>] [--mode <claude mode>]
                       [--sandbox <codex sandbox>] [--approval <codex approval>] [--on-uncertain retry|escalate]
                       [--reason <why>] [--idempotency <key>]
           halcyon jobs [--all] · halcyon job show|cancel|pause|resume <job> · halcyon job edit <job> [--prompt <t>] [--expected <rev>]
           halcyon escalations [--all] · halcyon answer <escalation> <answer> [--text <t>]
           halcyon responsibility add <scope> --prompt <t> [--cron "<m h d M w>"] [--zone <tz>] [--agent <a>] [--env <e>]
                       [--overlap skip|buffer|cancel|allow] [--catchup <1h>] [--jitter <5m>] [--claim <name>]...
           halcyon responsibilities · halcyon responsibility fire|pause|resume|remove <id>
           halcyon policy show <scope> · halcyon policy set <scope> <key>=<value>... [--expected <rev>]
           halcyon delegation issue <agent:name|identity:scope> --context <id> --ops <a,b> --scopes <x,y|*> [--expires <7d>]
           halcyon delegations · halcyon delegation revoke <id>
           halcyon capacity · halcyon capacity set <context> [--five-hour <70>] [--weekly <80>] [--switching on|off]
           halcyon account add <context> <id> --vendor claude|codex --kind subscription|api-key [--home <path>] [--no-background]
           halcyon account list · halcyon account status <context> <id> · halcyon account login <context> <id>
           halcyon open [<machine>] [<scope>] [--agent claude|codex|shell|ssh] [--account <id>] [--host <ssh host>] [--detach] [--deltas]
                       (`hal` is short for this. Alone it shows machines, scopes and tabs on one screen, and detaching from
                       a tab comes back to it. With a scope it returns to that scope's open tabs)
           halcyon sessions [--all] · halcyon attach <session> · halcyon close <session>
           halcyon evidence <job|attempt|session> | --since <1d> · halcyon snapshot [--to <folder>]
    Agents enrolled with a delegation pass --key-file <path> or set HALCYON_KEY_FILE.

"""

func duration(_ text: String) throws -> Double {
    let units: [Character: Double] = ["s": 1, "m": 60, "h": 3600, "d": 86400]
    guard let unit = text.last, let scale = units[unit], let value = Double(text.dropLast()), value >= 0 else {
        throw ScopeError("durations look like 30s, 10m, 2h or 7d")
    }
    return value * scale
}

func options(_ name: String, _ args: inout [String]) throws -> [String] {
    var out: [String] = []
    while let value = try option(name, &args) { out.append(value) }
    return out
}

func flag(_ name: String, _ args: inout [String]) -> Bool {
    defer { args.removeAll { $0 == name } }
    return args.contains(name)
}

func call(_ machine: ScopeMachine, _ method: String, _ params: [String: Any], key: String?) throws -> [String: Any] {
    var params = params
    if let key { params["key"] = key }
    return try WireClient(socket: Wire.socket(machine.settings)).call(method, params)
}

func table(_ rows: [[String]]) {
    guard let first = rows.first else { return }
    let widths = first.indices.map { column in rows.map { $0[column].count }.max() ?? 0 }
    for row in rows {
        print(zip(row, widths).enumerated().map { $0.offset == row.count - 1 ? $0.element.0 : $0.element.0.padding(toLength: $0.element.1, withPad: " ", startingAt: 0) }
            .joined(separator: "  "))
    }
}

func ago(_ value: Any?) -> String {
    guard let t = (value as? NSNumber)?.doubleValue else { return "—" }
    let s = Int(Date().timeIntervalSince1970 - t)
    return s < 60 ? "\(s)s ago" : s < 3600 ? "\(s / 60)m ago" : s < 86400 ? "\(s / 3600)h ago" : "\(s / 86400)d ago"
}

func text(_ value: Any?) -> String {
    switch value {
    case nil, is NSNull: "—"
    case let string as String: string
    default: "\(value!)"
    }
}

private let socketName = ProcessInfo.processInfo.environment["HALCYON_TMUX"] ?? "halcyon"

/// Runs a tmux command on Halcyon's server and returns its output, or nil when it fails.
func tmux(_ arguments: [String]) -> String? {
    guard let result = try? Platform.run(["tmux", "-u"] + (insideHalcyon ? [] : ["-L", socketName]) + arguments), result.status == 0 else { return nil }
    return result.out.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// This terminal is already one of Halcyon's tabs, or the picker over one.
var insideHalcyon: Bool {
    guard let path = ProcessInfo.processInfo.environment["TMUX"]?.split(separator: ",").first else { return false }
    return URL(filePath: String(path)).lastPathComponent == socketName
}

/// What the owner presses for tmux's prefix: told by the first `hal`, whose machine has the keyboard, else this machine's own setting.
func prefix(_ machine: ScopeMachine) -> String? {
    if insideHalcyon { return tmux(["show-options", "-qv", "@prefix"]).flatMap { $0.isEmpty ? nil : $0 } }
    return ProcessInfo.processInfo.environment["HALCYON_PREFIX"].flatMap { ScopeMachine.chord($0) ? $0 : nil } ?? machine.prefix
}

/// Goes to a scope's tabs, and to one of them when `window` names it. Returns when this terminal leaves them.
@MainActor
func show(_ group: String, _ window: String?, _ machine: ScopeMachine) throws -> Int32 {
    // Each view keeps the chord of the terminal that last opened it. Empty shows tmux's own name for the key.
    let label = prefix(machine) ?? "", link = givenLink() ?? ""
    func mark() { _ = tmux(["set-option", "-t", "=\(group):", "@prefix", label, ";", "set-option", "-t", "=\(group):", "@link", link]) }
    if insideHalcyon {
        // Keep this terminal's own view when the tab is already part of it.
        if let window, tmux(["list-windows", "-F", "#{window_id}"])?.split(separator: "\n").contains(Substring(window)) == true {
            _ = tmux(["select-window", "-t", window])
        } else {
            mark()
            _ = tmux(["switch-client", "-t", "=\(group):\(window ?? "")"])
        }
        return 0
    }
    // -u: without a UTF-8 locale tmux draws every symbol and box line as "_".
    let base = ["tmux", "-u", "-L", socketName]
    // A second terminal gets its own view of the same tabs, so each can show a different one. The view ends when it detaches.
    if tmux(["list-clients", "-t", "=\(group)", "-F", "x"])?.isEmpty == false {
        return try Terminal.run(base + ["new-session", "-t", "=\(group)", ";", "set-option", "destroy-unattached", "on", ";", "set-option", "@prefix", label, ";", "set-option", "@link", link] + (window.map { [";", "select-window", "-t", $0] } ?? []))
    }
    mark()
    return try Terminal.run(base + ["attach-session", "-t", "=\(group):\(window ?? "")"])
}

private func quote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

/// A command on another machine, over the owner's ssh.
func ssh(_ host: String, _ command: String, _ machine: ScopeMachine, terminal: Bool = false) -> [String] {
    // A remote command gets no login shell, so its path can lack the folder where `tools/linux.sh install` puts the link.
    // A key-only alias is plain SSH, which otherwise waits over a minute for a machine that is not there.
    [machine.ssh ?? "ssh"] + (terminal ? ["-t"] : []) + (terminal && machine.hosts[host] != nil ? ["-o", "ConnectTimeout=8"] : []) + [machine.hosts[host] ?? host, "PATH=\"$HOME/.local/bin:$PATH\" \(command)"]
}

/// Another machine's own `halcyon open`, over the owner's ssh. Its tabs live there, so they outlast the connection.
func remote(_ host: String, _ arguments: [String], _ machine: ScopeMachine, fleet: Fleet? = nil) -> [String] {
    let quoted = arguments.map(quote)
    let told = fleet.map { "HALCYON_MACHINES=\(quote($0.names.joined(separator: ","))) HALCYON_MACHINE=\(quote($0.names[$0.own])) HALCYON_VIEW=\($0.view) " } ?? ""
    let keys = prefix(machine).map { "HALCYON_PREFIX=\(quote($0)) " } ?? ""
    let terminal = isatty(0) != 0 && isatty(1) != 0
    return ssh(host, (["\(told)\(keys)halcyon \(terminal ? "relay " : "")open"] + quoted).joined(separator: " "), machine, terminal: terminal)
}

/// Adds an account to a Context and returns the folder its sign-in lives in, nil for the vendor's default one.
func addAccount(_ id: String, to context: String, vendor: String, kind: String, home path: String?, background: Bool,
                _ machine: ScopeMachine) throws -> String? {
    guard Account.vendors.contains(vendor), Account.kinds.contains(kind) else { throw ScopeError("vendor is claude or codex; kind is subscription or api-key") }
    guard ScopeName.valid(id, limit: 32) else { throw ScopeError("an account ID is up to 32 lowercase letters, digits and hyphens") }
    // One sign-in lives in each folder. When another account has the vendor's default one, this account gets its own.
    let taken = try ScopeRegistry.contexts(machine).keys.contains { other in
        (try ScopeRegistry.settings(other, machine)["accounts"] as? [[String: Any]] ?? []).contains { $0["vendor"] as? String == vendor && $0["home"] == nil }
    }
    let own = machine.settings.appending(path: "accounts/\(context)/\(id)", directoryHint: .isDirectory)
    let place = path ?? (taken ? own.path : nil)
    try ScopeRegistry.update(context, "accounts", machine) { old in
        var accounts = old as? [[String: Any]] ?? []
        guard !accounts.contains(where: { $0["id"] as? String == id }) else { throw ScopeError("account \(id) exists") }
        var entry: [String: Any] = ["id": id, "vendor": vendor, "kind": kind, "background": background]
        if let place { entry["home"] = place }
        accounts.append(entry)
        return accounts
    }
    if path == nil, taken {
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    return place
}

/// Replaces this process; returns only on failure.
func exec(_ arguments: [String]) {
    #if os(Linux)
    // Ignored while this process used sockets, and the next program would inherit that.
    signal(SIGPIPE, SIG_DFL)
    #endif
    let argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
    execvp(arguments[0], argv)
}

/// Hosts named in the owner's SSH config and the files it includes. Nothing else in it is used.
func sshHosts(_ file: String, home: String, depth: Int = 0) -> [String] {
    guard depth < 4, let text = try? String(contentsOfFile: file, encoding: .utf8) else { return [] }
    let found = Picker.ssh(config: text)
    return found.hosts + found.includes.flatMap { pattern -> [String] in
        let path = pattern.hasPrefix("~/") ? home + pattern.dropFirst(1) : pattern.hasPrefix("/") ? pattern : home + "/.ssh/" + pattern
        var matches = glob_t()
        defer { globfree(&matches) }
        guard glob(path, 0, nil, &matches) == 0 else { return [] }
        return (0..<Int(matches.gl_pathc)).compactMap { matches.gl_pathv[$0].map { String(cString: $0) } }
            .flatMap { sshHosts($0, home: home, depth: depth + 1) }
    }
}

/// Shows a scope's open tabs as they were left, or the screen to choose from. A new tab is always chosen.
@MainActor
func browse(_ machine: ScopeMachine, _ given: String?, tab: Bool, deltas: Bool, home: String, key: String?) throws -> Int32 {
    defer { Terminal.end() }
    var path: String?
    if let given {
        let matches = try scopes(machine).filter { $0.name == given || $0.path == ScopeRegistry.canonical(folder(given)) }
        guard matches.count == 1 else { throw ScopeError(matches.isEmpty ? "no scope \(given) in a Context" : "\(given) names more than one scope; give its path") }
        path = matches[0].path
        let sessions = try call(machine, "sessions.list", [:], key: key)["sessions"] as? [[String: Any]] ?? []
        if !tab, !deltas, let group = Picker.live(sessions, in: matches[0].path).last?["tmux"] as? String { return try show(group, nil, machine) }
    }
    return try Screen(machine, scope: path, only: tab, deltas: deltas, key: key, home: home).run()
}

/// Shows one tab, and gives the terminal its own colours back after it.
func attach(_ group: String, _ window: String?, _ machine: ScopeMachine) throws -> Int32 {
    try MainActor.assumeIsolated {
        defer { Terminal.end() }
        return try show(group, window, machine)
    }
}

func operations(_ args: inout [String], json: Bool, machine: ScopeMachine, home: String) throws -> Int32? {
    let keyFile = try option("--key-file", &args) ?? ProcessInfo.processInfo.environment["HALCYON_KEY_FILE"]
    let key = try keyFile.map { try String(contentsOfFile: $0, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) }
    func send(_ method: String, _ params: [String: Any] = [:]) throws -> [String: Any] { try call(machine, method, params, key: key) }
    func receipt(_ reply: [String: Any], _ success: String) throws -> Int32 {
        if json { try emit(reply); return 0 }
        let state = reply["receipt"] as? String ?? "verified"
        print(["admitted", "verified"].contains(state) ? success : "\(state): \(success)")
        return ["admitted", "verified", "superseded"].contains(state) ? 0 : 1
    }

    switch (args.first, args.dropFirst().first) {
    case ("status", _):
        let reply = try send("status")
        if json { try emit(reply); return 0 }
        print("halcyond \(text(reply["version"])) · protocol \(text(reply["protocol"])) · \(text(reply["machine"])) · pid \(text(reply["pid"]))")
        for (id, value) in (reply["contexts"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) {
            let context = value as? [String: Any] ?? [:]
            let accounts = (context["accounts"] as? [[String: Any]] ?? []).map { text($0["id"]) }.joined(separator: ", ")
            print("  \(id): generation \(text(context["generation"])), journal \(text(context["journal"]))\(context["readOnly"] as? Bool == true ? ", read-only" : "") · accounts \(accounts.isEmpty ? "none" : accounts)")
        }
        let runners = reply["runners"] as? [[String: Any]] ?? []
        print("Runners: \(runners.isEmpty ? "none" : runners.map { "\(text($0["id"])) \(text($0["state"])) pid \(text($0["pid"]))" }.joined(separator: "; "))")
        print("Sessions: \(text(reply["sessions"]))")
        for limit in reply["limits"] as? [[String: Any]] ?? [] {
            print("Limit \(text(limit["account"])) \(text(limit["window"])): \(text(limit["state"]))\((limit["used"] as? NSNumber).map { " \(Int($0.doubleValue))%" } ?? ""), \(limit["stale"] as? Bool == true ? "stale, " : "")observed \(ago(limit["observed_at"])) by \(text(limit["source"]))")
        }
        for entry in reply["recent"] as? [[String: Any]] ?? [] {
            print("Recent: \(ago(entry["at"])) \(text(entry["principal"])) \(text(entry["kind"])) \(text(entry["subject"]))")
        }
        for entry in reply["errors"] as? [[String: Any]] ?? [] {
            print("Error: \(ago(entry["at"])) \(text(entry["kind"])) \(text(entry["subject"])) \(jsonText(entry["data"] ?? [:]).prefix(160))")
        }
    case ("run", _):
        let prompt = try option("--prompt", &args), agent = try option("--agent", &args) ?? "claude"
        let env = try option("--env", &args) ?? "worktree", claims = try options("--claim", &args)
        let model = try option("--model", &args), deadline = try option("--deadline", &args), after = try option("--after", &args)
        let mode = try option("--mode", &args), sandbox = try option("--sandbox", &args), approval = try option("--approval", &args)
        let uncertain = try option("--on-uncertain", &args), reason = try option("--reason", &args) ?? "requested from the CLI"
        let idempotency = try option("--idempotency", &args)
        guard args.count == 2, let prompt else { throw Usage() }
        var overrides: [String: Any] = [:]
        if let mode { overrides["claudeMode"] = mode }
        if let sandbox { overrides["codexSandbox"] = sandbox }
        if let approval { overrides["codexApproval"] = approval }
        var params: [String: Any] = ["scope": args[1], "prompt": prompt, "agents": agent.split(separator: ",").map(String.init),
                                     "environment": env, "claims": claims, "overrides": overrides, "reason": reason]
        if let model { params["model"] = model }
        if let deadline { params["deadline"] = try duration(deadline) }
        if let after { params["after"] = try duration(after) }
        if let uncertain { params["onUncertain"] = uncertain }
        if let idempotency { params["idempotency"] = idempotency }
        let reply = try send("job.submit", params)
        return try receipt(reply, "Job \(text(reply["job"])) in \(text(reply["context"]))")
    case ("jobs", _):
        let reply = try send("jobs.list", ["all": flag("--all", &args)])
        if json { try emit(reply); return 0 }
        table([["JOB", "STATE", "AGENTS", "ENV", "SCOPE", "CREATED", "OUTCOME"]] + (reply["jobs"] as? [[String: Any]] ?? []).map {
            [text($0["id"]), text($0["state"]), text($0["agents"]), text($0["environment"]), ScopeName.of(URL(filePath: text($0["scope"]))),
             ago($0["created_at"]), String(text($0["outcome"]).prefix(70))]
        })
    case ("job", "show"):
        guard args.count == 3 else { throw Usage() }
        let reply = try send("job.show", ["job": args[2]])
        if json { try emit(reply); return 0 }
        let job = reply["job"] as? [String: Any] ?? [:]
        print("\(text(job["id"])) · \(text(job["state"])) · \(text(job["outcome"]))")
        print("  scope \(text(job["scope"])) · \(text(job["environment"])) · agents \(text(job["agents"])) · revision \(text(job["revision"]))")
        print("  by \(text(job["principal"])) (\(text(job["via"]))): \(text(job["reason"]))")
        print("  retries: work \(text(job["work_retries"])), infrastructure \(text(job["infra_retries"]))")
        print("  instruction: \(text(job["instruction"]).prefix(300))")
        for attempt in reply["attempts"] as? [[String: Any]] ?? [] {
            print("  attempt \(text(attempt["id"])): \(text(attempt["state"])) on \(text(attempt["account"])) (reported \(text(attempt["reported_account"]))) · session \(text(attempt["session"])) · \(text(attempt["error"]))")
            print("    evidence \(text(attempt["evidence"]))")
        }
        for escalation in reply["escalations"] as? [[String: Any]] ?? [] {
            print("  escalation \(text(escalation["id"])): \(text(escalation["kind"])) \(text(escalation["state"])) \(text(escalation["answer"]))")
        }
    case ("job", let verb?) where ["cancel", "pause", "resume"].contains(verb):
        guard args.count == 3 else { throw Usage() }
        return try receipt(try send("job.\(verb)", ["job": args[2]]), "\(verb.capitalized) \(args[2])")
    case ("job", "edit"):
        let prompt = try option("--prompt", &args), expected = try option("--expected", &args)
        guard args.count == 3 else { throw Usage() }
        var params: [String: Any] = ["job": args[2]]
        if let prompt { params["prompt"] = prompt }
        if let expected, let value = Int(expected) { params["expected"] = value }
        let reply = try send("job.edit", params)
        return try receipt(reply, "Edited \(args[2]), revision \(text(reply["revision"]))")
    case ("escalations", _):
        let reply = try send("escalations.list", ["all": flag("--all", &args)])
        if json { try emit(reply); return 0 }
        table([["ESCALATION", "KIND", "STATE", "FOR", "RAISED", "DETAIL"]] + (reply["escalations"] as? [[String: Any]] ?? []).map {
            [text($0["id"]), text($0["kind"]), text($0["state"]), text($0["job"] ?? $0["session"]), ago($0["created_at"]),
             String(jsonText($0["detail"] ?? [:]).prefix(90))]
        })
    case ("answer", _):
        let reply = try option("--text", &args)
        guard args.count == 3 else { throw Usage() }
        var params: [String: Any] = ["id": args[1], "answer": args[2]]
        if let reply { params["text"] = reply }
        return try receipt(try send("escalation.answer", params), "Answered \(args[1]): \(args[2])")
    case ("responsibility", "add"):
        let prompt = try option("--prompt", &args), cron = try option("--cron", &args), zone = try option("--zone", &args)
        let agent = try option("--agent", &args) ?? "claude", env = try option("--env", &args) ?? "worktree"
        let overlap = try option("--overlap", &args) ?? "skip", catchup = try option("--catchup", &args), jitter = try option("--jitter", &args)
        let claims = try options("--claim", &args)
        guard args.count == 3, let prompt else { throw Usage() }
        var params: [String: Any] = ["scope": args[2], "prompt": prompt, "trigger": cron ?? "manual", "agents": agent.split(separator: ",").map(String.init),
                                     "environment": env, "overlap": overlap, "claims": claims]
        if let zone { params["zone"] = zone }
        if let catchup { params["catchup"] = try duration(catchup) }
        if let jitter { params["jitter"] = try duration(jitter) }
        let reply = try send("responsibility.add", params)
        return try receipt(reply, "Responsibility \(text(reply["responsibility"]))")
    case ("responsibilities", _):
        let reply = try send("responsibilities.list")
        if json { try emit(reply); return 0 }
        table([["RESPONSIBILITY", "SCOPE", "TRIGGER", "ZONE", "OVERLAP", "PAUSED", "NEXT", "LAST FIRE"]] + (reply["responsibilities"] as? [[String: Any]] ?? []).map {
            let fire = ($0["fires"] as? [[String: Any]])?.first
            return [text($0["id"]), ScopeName.of(URL(filePath: text($0["scope"]))), text($0["trigger"]), text($0["zone"]), text($0["overlap"]),
                    ($0["paused"] as? NSNumber)?.intValue == 1 ? "yes" : "no",
                    ($0["next"] as? NSNumber).map { ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: $0.doubleValue)) } ?? "manual",
                    fire.map { "\(text($0["outcome"]))" } ?? "—"]
        })
    case ("responsibility", let verb?) where ["fire", "pause", "resume", "remove"].contains(verb):
        guard args.count == 3 else { throw Usage() }
        let method = verb == "resume" ? "responsibility.pause" : "responsibility.\(verb)"
        let reply = try send(method, ["id": args[2], "paused": verb == "pause"])
        return try receipt(reply, verb == "fire" ? "Fired \(args[2]): job \(text(reply["job"]))" : "\(verb.capitalized)d \(args[2])")
    case ("policy", "show"):
        guard args.count == 3 else { throw Usage() }
        let reply = try send("policy.show", ["scope": args[2]])
        if json { try emit(reply); return 0 }
        print("\(text(reply["scope"])) · revision \(text(reply["revision"]))")
        for (key, value) in (reply["policy"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) { print("  \(key) = \(jsonText(value))") }
    case ("policy", "set"):
        let expected = try option("--expected", &args)
        guard args.count >= 4 else { throw Usage() }
        var changes: [String: Any] = [:]
        for pair in args.dropFirst(3) {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { throw Usage() }
            changes[parts[0]] = parts[0] == "routes" ? parts[1].split(separator: ",").map(String.init)
                : parts[0] == "approvalWait" ? try duration(parts[1]) as Any : parts[1]
        }
        var params: [String: Any] = ["scope": args[2], "changes": changes]
        if let expected, let value = Int(expected) { params["expected"] = value }
        let reply = try send("policy.set", params)
        return try receipt(reply, "Policy revision \(text(reply["revision"]))")
    case ("delegation", "issue"):
        let context = try option("--context", &args), ops = try option("--ops", &args), scopes = try option("--scopes", &args)
        let expires = try option("--expires", &args)
        guard args.count == 3, let context, let ops, let scopes else { throw Usage() }
        var params: [String: Any] = ["holder": args[2], "context": context, "ops": ops.split(separator: ",").map(String.init),
                                     "scopes": scopes.split(separator: ",").map(String.init)]
        if let expires { params["expires"] = try duration(expires) }
        let reply = try send("delegation.issue", params)
        if json { try emit(reply); return 0 }
        print("Delegation \(text(reply["delegation"])) for \(args[2])")
        if let file = reply["keyFile"] as? String { print("  key file: \(file) — hand it to the agent; it passes --key-file or HALCYON_KEY_FILE") }
    case ("delegations", _):
        let reply = try send("delegations.list")
        if json { try emit(reply); return 0 }
        table([["DELEGATION", "HOLDER", "OPS", "SCOPES", "REVISION", "STATE", "EXPIRES"]] + (reply["delegations"] as? [[String: Any]] ?? []).map {
            [text($0["id"]), text($0["holder"]), text($0["ops"]), text($0["scopes"]), text($0["revision"]),
             ($0["revoked"] as? NSNumber)?.intValue == 1 ? "revoked" : "live",
             ($0["expires"] as? NSNumber).map { ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: $0.doubleValue)) } ?? "standing"]
        })
    case ("delegation", "revoke"):
        guard args.count == 3 else { throw Usage() }
        return try receipt(try send("delegation.revoke", ["id": args[2]]), "Revoked \(args[2])")
    case ("capacity", "set"):
        let five = try option("--five-hour", &args), weekly = try option("--weekly", &args), switching = try option("--switching", &args)
        guard args.count == 3 else { throw Usage() }
        try ScopeRegistry.update(args[2], "capacity", machine) { old in
            var capacity = old as? [String: Any] ?? [:]
            var reserve = capacity["reserve"] as? [String: Any] ?? [:]
            if let five, let value = Double(five) { reserve["five-hour"] = value }
            if let weekly, let value = Double(weekly) { reserve["weekly"] = value }
            capacity["reserve"] = reserve
            if let switching { capacity["switching"] = switching == "on" }
            return capacity
        }
        print("Capacity settings for \(args[2]) saved")
    case ("capacity", _):
        let reply = try send("capacity.show")
        if json { try emit(reply); return 0 }
        for account in reply["accounts"] as? [[String: Any]] ?? [] {
            print("\(text(account["context"]))/\(text(account["account"])) (\(text(account["vendor"]))): \(account["admit"] as? Bool == true ? "admits" : "holds") background work — \(text(account["reason"]))")
            for window in account["basis"] as? [[String: Any]] ?? [] {
                print("  \(text(window["window"])): \(text(window["state"]))\((window["used"] as? NSNumber).map { " \(Int($0.doubleValue))%" } ?? ""), \(text(window["age"]))s old, from \(text(window["source"]))")
            }
        }
    case ("account", "add"):
        let vendor = try option("--vendor", &args), kind = try option("--kind", &args), path = try option("--home", &args)
        let background = !flag("--no-background", &args)
        guard args.count == 4, let vendor, let kind else { throw Usage() }
        let place = try addAccount(args[3], to: args[2], vendor: vendor, kind: kind, home: path, background: background, machine)
        print("Added \(args[3]) to \(args[2]), in \(place ?? "the vendor's default folder"). Sign in with `halcyon account login \(args[2]) \(args[3])`")
    case ("account", "list"):
        var rows = [["CONTEXT", "ACCOUNT", "VENDOR", "KIND", "BACKGROUND", "HOME"]]
        for id in try ScopeRegistry.contexts(machine).keys.sorted() {
            for account in (try ScopeRegistry.settings(id, machine)["accounts"] as? [[String: Any]] ?? []).compactMap(Account.init) {
                rows.append([id, account.id, account.vendor, account.kind, account.background ? "yes" : "no", account.home ?? "vendor default"])
            }
        }
        table(rows)
    case ("account", "status"):
        guard args.count == 4 else { throw Usage() }
        let reply = try send("account.status", ["context": args[2], "account": args[3]])
        if json { try emit(reply); return 0 }
        print("\(args[3]): \(reply["signedIn"] as? Bool == true ? "signed in as \(text(reply["identity"]))" : "not signed in") (\(text(reply["checkedWith"])))")
    case ("account", "login"):
        guard args.count == 4 else { throw Usage() }
        guard let account = (try ScopeRegistry.settings(args[2], machine)["accounts"] as? [[String: Any]] ?? []).compactMap(Account.init)
            .first(where: { $0.id == args[3] }) else { throw ScopeError("no account \(args[3]) in \(args[2])") }
        for (name, value) in account.variables(expanding: home) { setenv(name, value, 1) }
        let command = account.vendor == "claude" ? "claude auth login" : "codex login"
        print("A shell for \(args[2])/\(args[3]). Sign in with `\(command)`, then exit. Halcyon never sees the credential.")
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/sh"
        exec([shell, "-l"])
        throw ScopeError("cannot start \(shell)")
    case ("open", let host?) where machine.machines.contains(host) && args.count == 2 && !json && isatty(0) != 0 && isatty(1) != 0:
        return try MainActor.assumeIsolated {
            defer { Terminal.end() }
            return try Screen(machine, scope: nil, only: false, key: key, home: home).run(on: host)
        }
    case ("open", let host?) where machine.machines.contains(host):
        let arguments = Array(args.dropFirst(2)) + (json ? ["--json"] : [])
        return try MainActor.assumeIsolated {
            defer { Terminal.end() }
            let status = try connect(host, arguments, machine)
            guard status == Relay.lost else { return status }
            print("\u{1b}[?1049lLost the connection to \(host). Its tabs keep running there.")
            return 255
        }
    case ("open", _):
        let agent = try option("--agent", &args), account = try option("--account", &args), host = try option("--host", &args)
        let detach = flag("--detach", &args), tab = flag("--tab", &args), deltas = flag("--deltas", &args)
        guard args.count <= 2 else { throw Usage() }
        if agent == nil, account == nil, host == nil, !json, !detach, isatty(0) != 0, isatty(1) != 0 {
            // A new tab belongs to the scope of the tab it is asked from.
            let given = args.count == 2 ? args[1] : tab && insideHalcyon ? tmux(["display-message", "-p", "#{@scope}"]) : nil
            return try MainActor.assumeIsolated { try browse(machine, given, tab: tab, deltas: deltas, home: home, key: key) }
        }
        guard args.count == 2 else { throw Usage() }
        var params: [String: Any] = ["scope": args[1]]
        if let agent { params["agent"] = agent }
        if let account { params["account"] = account }
        if let host { (params["host"], params["agent"]) = (host, "ssh") }
        let reply = try send("session.open", params)
        if json { try emit(reply); return 0 }
        let session = text(reply["session"])
        if detach || isatty(1) == 0 {
            print("Session \(session) · attach with `halcyon attach \(session)`")
            return 0
        }
        return try attach(text(reply["tmux"]), reply["window"] as? String, machine)
    case ("sessions", _):
        let reply = try send("sessions.list", ["all": flag("--all", &args)])
        if json { try emit(reply); return 0 }
        table([["SESSION", "STATE", "AGENT", "ACCOUNT", "SCOPE", "STARTED", "SHOWN", "WAITING"]] + (reply["sessions"] as? [[String: Any]] ?? []).map {
            [text($0["id"]), text($0["state"]), text($0["agent"]), text($0["account"] as? String ?? $0["host"]), ScopeName.of(URL(filePath: text($0["scope"]))), ago($0["started_at"]),
             $0["attached"] as? Bool == true ? "yes" : "no", $0["waiting"] as? Bool == true ? "yes" : "no"]
        })
    case ("attach", _):
        guard args.count == 2 else { throw Usage() }
        let live = try send("sessions.list")["sessions"] as? [[String: Any]] ?? []
        guard let session = live.first(where: { $0["id"] as? String == args[1] }) else { throw ScopeError("no live session \(args[1])") }
        return try attach(text(session["tmux"]), session["window"] as? String, machine)
    case ("relay", _?):
        return try MainActor.assumeIsolated {
            defer { Terminal.end() }
            return try relay(Array(args.dropFirst()) + (json ? ["--json"] : []), machine, home: home)
        }
    case ("close", _):
        guard args.count == 2 else { throw Usage() }
        return try receipt(try send("session.close", ["session": args[1]]), "Closed \(args[1])")
    case ("evidence", _):
        let since = try option("--since", &args)
        var params: [String: Any] = [:]
        if let since { params["since"] = Date().timeIntervalSince1970 - (try duration(since)) }
        else {
            guard args.count == 2 else { throw Usage() }
            let id = args[1]
            params[id.hasPrefix("ses-") ? "session" : id.contains("-a") && id.split(separator: "-").count == 3 ? "attempt" : "job"] = id
        }
        let reply = try send("evidence.bundle", params)
        if json { try emit(reply); return 0 }
        print("Bundle: \(text(reply["path"]))")
    case ("snapshot", _):
        let to = try option("--to", &args)
        let reply = try send("snapshot", to.map { ["to": folder($0).path] } ?? [:])
        if json { try emit(reply); return 0 }
        print("Snapshot: \(text(reply["path"]))")
    default:
        return nil
    }
    return 0
}
