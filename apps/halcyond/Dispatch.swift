import Darwin
import Foundation
import Operations
import Scopes

/// The operation catalog over the socket. Every command records its principal; replies carry P0-04 receipts.
extension Daemon {
    static let methods: Set = [
        "ping", "status", "journal.read",
        "job.submit", "jobs.list", "job.show", "job.cancel", "job.pause", "job.resume", "job.edit",
        "escalations.list", "escalation.answer",
        "responsibility.add", "responsibilities.list", "responsibility.fire", "responsibility.pause", "responsibility.remove",
        "policy.show", "policy.set",
        "delegation.issue", "delegations.list", "delegation.revoke",
        "capacity.show", "account.status",
        "session.open", "sessions.list", "session.close", "session.hook", "session.statusline", "session.closed",
        "evidence.bundle", "snapshot",
    ]

    func dispatch(_ method: String, _ params: [String: Any], _ principal: Principal) throws -> [String: Any] {
        guard Self.methods.contains(method) else { throw Failure("unknown method \(method)") }
        // A replayed idempotency key returns the first reply.
        if let key = params["idempotency"] as? String, method != "job.submit", let engine = allEngines().first {
            if let stored = try engine.ledger.row("SELECT reply FROM receipts WHERE key=?", [.text("\(method):\(key)")])?["reply"]?.text {
                var reply = jsonObject(stored)
                reply["replayed"] = true
                return reply
            }
            let reply = try perform(method, params, principal)
            try engine.ledger.run("INSERT OR IGNORE INTO receipts(key,reply,at) VALUES(?,?,?)", [.text("\(method):\(key)"), .text(jsonText(reply)), .real(engine.now)])
            return reply
        }
        return try perform(method, params, principal)
    }

    func row(_ row: Row, context: String) -> [String: Any] {
        var out = row.mapValues(\.json)
        out["context"] = context
        return out
    }

    func findJob(_ params: [String: Any]) throws -> (Engine, Row) {
        guard let id = params["job"] as? String else { throw Failure("a job is required") }
        for engine in allEngines() { if let job = try engine.job(id) { return (engine, job) } }
        throw Failure("no job \(id)")
    }

    func perform(_ method: String, _ p: [String: Any], _ principal: Principal) throws -> [String: Any] {
        let now = Date().timeIntervalSince1970
        switch method {
        case "ping":
            return ["pong": now, "principal": principal.record]
        case "status":
            return try status()
        case "journal.read":
            guard let context = p["context"] as? String else { throw Failure("a context is required") }
            let engine = try engine(context)
            try authorize(principal, .observe, engine, scope: nil)
            let after = (p["after"] as? NSNumber)?.int64Value ?? 0
            let limit = min((p["limit"] as? NSNumber)?.intValue ?? 1000, 10000)
            let rows = try engine.ledger.rows("SELECT * FROM journal WHERE seq>? ORDER BY seq LIMIT ?", [.int(after), .int(Int64(limit))])
            return ["epoch": engine.epoch, "generation": engine.generation, "entries": rows.map { r -> [String: Any] in
                var item = r.mapValues(\.json)
                item["data"] = jsonObject(r["data"]?.text)
                return item
            }]

        case "job.submit":
            let (scope, context) = try resolve(p["scope"] as? String)
            let engine = try engine(context)
            try authorize(principal, .submit, engine, scope: scope)
            let environment = Environment(rawValue: p["environment"] as? String ?? "worktree")
            guard let environment else { throw Failure("environment is worktree, checkout or host") }
            let (receipt, job) = try engine.submit(
                scope: scope, agents: p["agents"] as? [String] ?? ["claude"], environment: environment, instruction: p["prompt"] as? String ?? "",
                claims: p["claims"] as? [String] ?? [], model: p["model"] as? String,
                deadline: (p["deadline"] as? NSNumber).map { now + $0.doubleValue }, notBefore: (p["after"] as? NSNumber).map { now + $0.doubleValue },
                overrides: p["overrides"] as? [String: Any] ?? [:], onUncertain: p["onUncertain"] as? String,
                reason: p["reason"] as? String ?? "", origin: "cli", idempotency: p["idempotency"] as? String, by: principal)
            return ["receipt": receipt.rawValue, "job": job, "context": context]
        case "jobs.list":
            var out: [[String: Any]] = []
            let all = p["all"] as? Bool ?? false
            for engine in allEngines() {
                try authorize(principal, .observe, engine, scope: nil)
                let filter = all ? "" : "WHERE state NOT IN ('succeeded','failed','cancelled') OR ended_at>\(now - 86400)"
                for job in try engine.ledger.rows("SELECT * FROM jobs \(filter) ORDER BY created_at DESC LIMIT 200") { out.append(row(job, context: engine.context)) }
            }
            return ["jobs": out]
        case "job.show":
            let (engine, job) = try findJob(p)
            try authorize(principal, .observe, engine, scope: job["scope"]?.text)
            let id = job["id"]?.text ?? ""
            return ["job": row(job, context: engine.context),
                    "attempts": try engine.ledger.rows("SELECT * FROM attempts WHERE job=? ORDER BY number", [.text(id)]).map { row($0, context: engine.context) },
                    "escalations": try engine.ledger.rows("SELECT * FROM escalations WHERE job=? ORDER BY created_at", [.text(id)]).map { row($0, context: engine.context) },
                    "evidence": folder(engine.context, attempt: "").path]
        case "job.cancel":
            let (engine, job) = try findJob(p)
            try authorize(principal, .cancel, engine, scope: job["scope"]?.text)
            let (receipt, live) = try engine.cancel(job["id"]?.text ?? "", by: principal)
            if let live, let pid = try engine.attempt(live)?["pid"]?.int { kill(pid_t(pid), SIGTERM) }
            return ["receipt": receipt.rawValue]
        case "job.pause", "job.resume":
            let (engine, job) = try findJob(p)
            try authorize(principal, .pause, engine, scope: job["scope"]?.text)
            return ["receipt": try engine.pause(job["id"]?.text ?? "", method == "job.pause", by: principal).rawValue]
        case "job.edit":
            let (engine, job) = try findJob(p)
            try authorize(principal, .edit, engine, scope: job["scope"]?.text)
            var changes: [String: Any] = [:]
            if let text = p["prompt"] as? String { changes["instruction"] = text }
            if let overrides = p["overrides"] as? [String: Any] { changes["overrides"] = overrides }
            if let deadline = (p["deadline"] as? NSNumber)?.doubleValue { changes["deadline"] = now + deadline }
            let (receipt, revision) = try engine.edit(job["id"]?.text ?? "", expected: (p["expected"] as? NSNumber)?.int64Value, changes: changes, by: principal)
            return ["receipt": receipt.rawValue, "revision": revision]

        case "escalations.list":
            var out: [[String: Any]] = []
            for engine in allEngines() {
                try authorize(principal, .observe, engine, scope: nil)
                let filter = p["all"] as? Bool == true ? "" : "WHERE state='open'"
                for item in try engine.ledger.rows("SELECT * FROM escalations \(filter) ORDER BY created_at DESC LIMIT 200") {
                    var entry = row(item, context: engine.context)
                    entry["detail"] = jsonObject(item["detail"]?.text)
                    out.append(entry)
                }
            }
            return ["escalations": out]
        case "escalation.answer":
            guard let id = p["id"] as? String, let answer = p["answer"] as? String else { throw Failure("an escalation and an answer are required") }
            for engine in allEngines() {
                guard let item = try engine.ledger.row("SELECT * FROM escalations WHERE id=?", [.text(id)]) else { continue }
                var scope = item["job"]?.text.flatMap { try? engine.job($0)?["scope"]?.text }
                if scope == nil, let session = item["session"]?.text { scope = try engine.ledger.row("SELECT scope FROM sessions WHERE id=?", [.text(session)])?["scope"]?.text }
                try authorize(principal, .answer, engine, scope: scope)
                let (receipt, answered) = try engine.answer(id, answer, text: p["text"] as? String, by: principal)
                if receipt == .verified, let answered { deliver(engine, answered) }
                return ["receipt": receipt.rawValue]
            }
            throw Failure("no escalation \(id)")

        case "responsibility.add":
            let (scope, context) = try resolve(p["scope"] as? String)
            let engine = try engine(context)
            try authorize(principal, .schedule, engine, scope: scope)
            let id = try engine.responsibility(
                scope: scope, trigger: p["trigger"] as? String ?? "manual", zone: p["zone"] as? String ?? TimeZone.current.identifier,
                instruction: p["prompt"] as? String ?? "", agents: p["agents"] as? [String] ?? ["claude"],
                environment: Environment(rawValue: p["environment"] as? String ?? "worktree") ?? .worktree, overlap: p["overlap"] as? String ?? "skip",
                catchup: (p["catchup"] as? NSNumber)?.doubleValue ?? 0, jitter: (p["jitter"] as? NSNumber)?.doubleValue ?? 0,
                claims: p["claims"] as? [String] ?? [], overrides: p["overrides"] as? [String: Any] ?? [:], by: principal)
            return ["receipt": Receipt.verified.rawValue, "responsibility": id]
        case "responsibilities.list":
            var out: [[String: Any]] = []
            for engine in allEngines() {
                try authorize(principal, .observe, engine, scope: nil)
                for item in try engine.ledger.rows("SELECT * FROM responsibilities WHERE removed=0 ORDER BY created_at") {
                    var entry = row(item, context: engine.context)
                    if let cron = try? Cron(item["trigger"]?.text ?? "", zone: item["zone"]?.text ?? "UTC"),
                       let next = cron.next(after: Date(timeIntervalSince1970: item["last_nominal"]?.real ?? now)) { entry["next"] = next.timeIntervalSince1970 }
                    entry["fires"] = try engine.ledger.rows("SELECT * FROM fires WHERE responsibility=? ORDER BY nominal DESC LIMIT 5", [item["id"] ?? .null]).map { $0.mapValues(\.json) }
                    out.append(entry)
                }
            }
            return ["responsibilities": out]
        case "responsibility.fire", "responsibility.pause", "responsibility.remove":
            guard let id = p["id"] as? String else { throw Failure("a responsibility is required") }
            for engine in allEngines() {
                guard let item = try engine.ledger.row("SELECT * FROM responsibilities WHERE id=? AND removed=0", [.text(id)]) else { continue }
                if method == "responsibility.fire" {
                    let (receipt, job) = try engine.fire(id, by: principal)
                    return ["receipt": receipt.rawValue, "job": job ?? NSNull()]
                }
                try authorize(principal, .schedule, engine, scope: item["scope"]?.text)
                if method == "responsibility.pause" {
                    try engine.ledger.run("UPDATE responsibilities SET paused=? WHERE id=?", [.int(p["paused"] as? Bool == false ? 0 : 1), .text(id)])
                } else {
                    try engine.ledger.run("UPDATE responsibilities SET removed=1 WHERE id=?", [.text(id)])
                }
                try engine.journal(method, principal, id, ["paused": p["paused"] ?? NSNull()])
                return ["receipt": Receipt.verified.rawValue]
            }
            throw Failure("no responsibility \(id)")

        case "policy.show":
            let (scope, context) = try resolve(p["scope"] as? String)
            let engine = try engine(context)
            try authorize(principal, .observe, engine, scope: scope)
            let (policy, revision) = try engine.policy(scope: scope)
            return ["scope": scope, "revision": revision, "policy": policy.json]
        case "policy.set":
            let (scope, context) = try resolve(p["scope"] as? String)
            let engine = try engine(context)
            try authorize(principal, .policy, engine, scope: scope)
            let (receipt, revision) = try engine.setPolicy(scope: scope, changes: p["changes"] as? [String: Any] ?? [:],
                                                           expected: (p["expected"] as? NSNumber)?.int64Value, by: principal)
            return ["receipt": receipt.rawValue, "revision": revision]

        case "delegation.issue":
            guard principal.isOwner else { throw Failure("denied: only the owner issues delegations") }
            guard let context = p["context"] as? String, let holder = p["holder"] as? String else { throw Failure("a context and a holder are required") }
            let engine = try engine(context)
            var key: String?, file: URL?
            if holder.hasPrefix("agent:") {
                let name = String(holder.dropFirst(6))
                guard ScopeName.valid(name, limit: 32) else { throw Failure("an agent name is up to 32 lowercase letters, digits and hyphens") }
                key = Keys.make()
                file = try FileManager.default.folder(settings.appending(path: "agents")).appending(path: "\(name).key")
            }
            let id = try engine.issue(holder: holder, ops: p["ops"] as? [String] ?? [], scopes: p["scopes"] as? [String] ?? [],
                                      expires: (p["expires"] as? NSNumber).map { now + $0.doubleValue }, keyHash: key.map(Keys.hash), by: principal)
            if let key, let file {
                FileManager.default.createFile(atPath: file.path, contents: Data((key + "\n").utf8), attributes: [.posixPermissions: 0o600])
            }
            return ["receipt": Receipt.verified.rawValue, "delegation": id, "keyFile": file?.path ?? NSNull()]
        case "delegations.list":
            var out: [[String: Any]] = []
            for engine in allEngines() {
                try authorize(principal, .observe, engine, scope: nil)
                for item in try engine.ledger.rows("SELECT id, holder, ops, scopes, expires, revision, revoked, issued_at FROM delegations ORDER BY issued_at DESC") {
                    out.append(row(item, context: engine.context))
                }
            }
            return ["delegations": out]
        case "delegation.revoke":
            guard let id = p["id"] as? String else { throw Failure("a delegation is required") }
            for engine in allEngines() where try engine.ledger.row("SELECT id FROM delegations WHERE id=?", [.text(id)]) != nil {
                try engine.revoke(id, by: principal)
                return ["receipt": Receipt.verified.rawValue]
            }
            throw Failure("no delegation \(id)")

        case "capacity.show":
            var out: [[String: Any]] = []
            for engine in allEngines() {
                try authorize(principal, .observe, engine, scope: nil)
                let (reserve, switching) = capacitySettings(engine.context)
                for account in accounts(engine.context) {
                    let decision = try engine.admission(account: account, reserve: reserve)
                    out.append(["context": engine.context, "account": account.id, "vendor": account.vendor, "background": account.background,
                                "admit": decision.admit, "reason": decision.reason, "basis": decision.basis, "switching": switching,
                                "reserve": reserve])
                }
            }
            return ["accounts": out]
        case "account.status":
            guard let context = p["context"] as? String, let id = p["account"] as? String,
                  let account = accounts(context).first(where: { $0.id == id }) else { throw Failure("no such account") }
            var env = System.base
            for (key, value) in account.variables(expanding: home.path) { env[key] = value }
            let claude = account.vendor == "claude"
            let command = claude ? ["claude", "auth", "status", "--json"] : ["codex", "app-server"]
            let found = claude ? jsonObject(try System.run(command, env: env).out) : try System.codexAccount(command, env: env)
            let signedIn = claude ? found["loggedIn"] as? Bool == true : found["type"] != nil
            // A person can belong to several organizations with one address, so the organization is part of who this is.
            let email = found["email"] as? String, group = found[claude ? "orgName" : "workspaceName"] as? String
            let identity = [email ?? found[claude ? "authMethod" : "type"] as? String, group.flatMap { $0.contains(email ?? $0) ? nil : $0 },
                            found[claude ? "subscriptionType" : "planType"] as? String].compactMap { $0 }.joined(separator: " · ")
            identities["\(context)/\(id)"] = signedIn ? identity : nil
            return ["account": id, "signedIn": signedIn, "identity": identity, "checkedWith": command.joined(separator: " ")]

        case "session.open":
            return try openSession(p, principal)
        case "sessions.list":
            return ["sessions": sessions(p)]
        case "session.close":
            guard let id = p["session"] as? String, let engine = sessionEngine(id) else { throw Failure("unknown session") }
            let scope = try engine.ledger.row("SELECT scope FROM sessions WHERE id=?", [.text(id)])?["scope"]?.text
            try authorize(principal, .cancel, engine, scope: scope)
            _ = try? tmux(["kill-session", "-t", "=\(id)"])
            endSession(engine, id)
            return ["receipt": Receipt.verified.rawValue]
        case "session.hook":
            return try sessionHook(p)
        case "session.statusline":
            return try sessionStatus(p)
        case "session.closed":
            if let id = p["session"] as? String, let engine = sessionEngine(id) { endSession(engine, id) }
            return ["receipt": Receipt.verified.rawValue]

        case "evidence.bundle":
            for engine in allEngines() { try authorize(principal, .observe, engine, scope: nil) }
            return try bundle(p)
        case "snapshot":
            guard principal.isOwner else { throw Failure("denied: snapshots are owner only") }
            return try snapshot(to: p["to"] as? String)
        default:
            throw Failure("unknown method \(method)")
        }
    }
}
