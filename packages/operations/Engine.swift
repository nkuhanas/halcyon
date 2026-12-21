import Foundation
import Scopes

/// What halcyond must start after admission.
package struct Launch: Sendable {
    package let attempt, job, scope, account, vendor, nonce, instruction: String
    package let environment: Environment
    package let number: Int
    package let policy: Policy
    package let policyRevision: Int64
    package let model: String?
    /// The agent session to resume, when the previous attempt ran on the same account.
    package let resume: String?
    package let previous: String?
}

/// One Context's jobs, attempts, escalations, schedules, delegations and capacity, over its ledger.
/// Pure: halcyond does the spawning, git and file work and reports back.
package final class Engine {
    package let ledger: Ledger
    package let context, machine: String
    private let clock: () -> Double

    package init(ledger: Ledger, context: String, machine: String, clock: @escaping () -> Double = { Date().timeIntervalSince1970 }) throws {
        self.ledger = ledger
        self.context = context
        self.machine = machine
        self.clock = clock
        try ledger.transaction {
            if try ledger.meta("machine") == nil {
                try ledger.setMeta("schema", "1")
                try ledger.setMeta("machine", machine)
                try ledger.setMeta("context", context)
                try ledger.setMeta("generation", "1")
                try ledger.setMeta("epoch", UUID().uuidString.lowercased())
            }
        }
    }

    package var now: Double { clock() }
    package var generation: Int64 { Int64((try? ledger.meta("generation")) ?? "1") ?? 1 }
    package var epoch: String { (try? ledger.meta("epoch")) ?? "" }
    /// A ledger restored from another machine is history only: no work runs from it.
    package var readOnly: Bool { (try? ledger.meta("machine")) != machine || (try? ledger.meta("readonly")) == "1" }

    @discardableResult
    package func journal(_ kind: String, _ principal: Principal, _ subject: String, _ data: [String: Any] = [:]) throws -> Int64 {
        var record = data
        record["principal"] = principal.record
        return try ledger.journal(kind, principal: principal.id, subject: subject, record, at: now)
    }

    // MARK: Authority

    /// Whether a principal may perform an operation on a scope, at the delegation's current revision.
    package func authorize(_ principal: Principal, _ operation: OperationKind, scope: String?) throws -> String? {
        if principal.isOwner { return nil }
        guard operation.delegable else { return "\(operation.rawValue) is owner only" }
        guard let id = principal.delegation, let row = try ledger.row("SELECT * FROM delegations WHERE id=?", [.text(id)]) else {
            return "no delegation"
        }
        if row["revoked"]?.int == 1 { return "delegation \(id) revoked" }
        if let expires = row["expires"]?.real, expires <= now { return "delegation \(id) expired" }
        let ops = Set((row["ops"]?.text ?? "").split(separator: ",").map(String.init))
        guard ops.contains(operation.rawValue) else { return "delegation \(id) does not allow \(operation.rawValue)" }
        let scopes = (row["scopes"]?.text ?? "").split(separator: ",").map(String.init)
        // Delegations name scopes by name; records carry paths.
        if let scope = scope.map({ ScopeName.of(URL(filePath: $0)) }), !scopes.contains("*"), !scopes.contains(scope) {
            return "delegation \(id) does not cover \(scope)"
        }
        if let attempt = principal.attempt {
            guard let live = try ledger.row("SELECT state FROM attempts WHERE id=?", [.text(attempt)])?["state"]?.text,
                  AttemptState(rawValue: live)?.live == true else { return "grant ended with attempt \(attempt)" }
        }
        return nil
    }

    /// The delegation a holder acts on, if any.
    package func delegation(holder: String) throws -> Row? {
        try ledger.row("SELECT * FROM delegations WHERE holder=? AND revoked=0 ORDER BY issued_at DESC LIMIT 1", [.text(holder)])
    }

    package func delegation(keyHash: String) throws -> Row? {
        try ledger.row("SELECT * FROM delegations WHERE key_hash=? AND revoked=0", [.text(keyHash)])
    }

    package func issue(holder: String, ops: [String], scopes: [String], expires: Double?, keyHash: String?, by principal: Principal) throws -> String {
        guard principal.isOwner else { throw LedgerError(description: "only the owner issues delegations") }
        for op in ops {
            guard let operation = OperationKind(rawValue: op), operation.delegable else { throw LedgerError(description: "\(op) cannot be delegated") }
        }
        guard holder.hasPrefix("agent:") || holder.hasPrefix("identity:") else {
            throw LedgerError(description: "a holder is agent:<name> or identity:<scope name>")
        }
        let id = newID("del")
        try ledger.transaction {
            try ledger.run("UPDATE delegations SET revoked=1, revision=revision+1 WHERE holder=? AND revoked=0", [.text(holder)])
            try ledger.run("INSERT INTO delegations(id,holder,ops,scopes,expires,issued_at,key_hash) VALUES(?,?,?,?,?,?,?)",
                           [.text(id), .text(holder), .text(ops.joined(separator: ",")), .text(scopes.joined(separator: ",")),
                            expires.map { .real($0) } ?? .null, .real(now), keyHash.map { .text($0) } ?? .null])
            try journal("delegation.issued", principal, id, ["holder": holder, "ops": ops, "scopes": scopes, "expires": expires ?? NSNull()])
        }
        return id
    }

    package func revoke(_ id: String, by principal: Principal) throws {
        guard principal.isOwner else { throw LedgerError(description: "only the owner revokes delegations") }
        try ledger.transaction {
            guard try ledger.run("UPDATE delegations SET revoked=1, revision=revision+1 WHERE id=? AND revoked=0", [.text(id)]) == 1 else {
                throw LedgerError(description: "no live delegation \(id)")
            }
            try journal("delegation.revoked", principal, id)
        }
    }

    // MARK: Policy

    package func policy(scope: String) throws -> (Policy, Int64) {
        guard let row = try ledger.row("SELECT * FROM policies WHERE scope=?", [.text(scope)]) else { return (Policy(), 0) }
        return (Policy(jsonObject(row["document"]?.text)), row["revision"]?.int ?? 0)
    }

    /// Changes a scope's policy if `expected` is its current revision.
    package func setPolicy(scope: String, changes: [String: Any], expected: Int64?, by principal: Principal) throws -> (Receipt, Int64) {
        try Policy.validate(changes)
        return try ledger.transaction {
            let (current, revision) = try policy(scope: scope)
            if let expected, expected != revision { return (.stale, revision) }
            let next = current.applying(changes)
            try ledger.run("INSERT INTO policies(scope,revision,document) VALUES(?,?,?) ON CONFLICT(scope) DO UPDATE SET revision=excluded.revision, document=excluded.document",
                           [.text(scope), .int(revision + 1), .text(jsonText(next.json))])
            try journal("policy.changed", principal, scope, ["revision": revision + 1, "changes": changes])
            return (.verified, revision + 1)
        }
    }

    // MARK: Jobs

    /// Records a job. A replayed idempotency key returns the first job.
    package func submit(scope: String, agents: [String], environment: Environment, instruction: String, claims: [String] = [],
                        model: String? = nil, deadline: Double? = nil, notBefore: Double? = nil, overrides: [String: Any] = [:],
                        onUncertain: String? = nil, reason: String, origin: String, idempotency: String?, by principal: Principal) throws -> (Receipt, String) {
        guard !readOnly else { return (.denied, "this ledger is history only") }
        try Policy.validate(overrides)
        guard !agents.isEmpty, agents.allSatisfy(Account.vendors.contains) else { throw LedgerError(description: "agents are claude or codex") }
        guard !instruction.isEmpty else { throw LedgerError(description: "an instruction is required") }
        if environment == .host, claims.isEmpty { throw LedgerError(description: "host work names at least one claim, such as service:nginx") }
        let uncertain = onUncertain ?? (environment == .host ? "escalate" : "retry")
        guard uncertain == "retry" || uncertain == "escalate" else { throw LedgerError(description: "after uncertain effects: retry or escalate") }
        return try ledger.transaction {
            if let idempotency, let row = try ledger.row("SELECT id FROM jobs WHERE idempotency=?", [.text(idempotency)]) {
                return (.superseded, row["id"]?.text ?? "")
            }
            let id = newID("job")
            let state: JobState = (notBefore ?? 0) > now ? .blocked : .queued
            try ledger.run("""
                INSERT INTO jobs(id,scope,executor,agents,model,environment,instruction,claims,state,created_at,principal,via,reason,origin,
                overrides,on_uncertain,not_before,deadline,idempotency) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                """, [.text(id), .text(scope), .text("harness"), .text(agents.joined(separator: ",")), model.map { .text($0) } ?? .null,
                      .text(environment.rawValue), .text(instruction), .text(claims.joined(separator: ",")), .text(state.rawValue),
                      .real(now), .text(principal.id), .text(principal.method.rawValue), .text(reason), .text(origin),
                      .text(jsonText(overrides)), .text(uncertain), notBefore.map { .real($0) } ?? .null,
                      deadline.map { .real($0) } ?? .null, idempotency.map { .text($0) } ?? .null])
            try journal("job.submitted", principal, id, ["scope": scope, "agents": agents, "environment": environment.rawValue,
                                                         "instruction": instruction, "reason": reason, "origin": origin,
                                                         "overrides": overrides, "claims": claims])
            return (.admitted, id)
        }
    }

    package func job(_ id: String) throws -> Row? { try ledger.row("SELECT * FROM jobs WHERE id=?", [.text(id)]) }

    /// Cancels a job: a live attempt is stopped by halcyond, which reports it as cancelled.
    package func cancel(_ id: String, by principal: Principal) throws -> (Receipt, String?) {
        try ledger.transaction {
            guard let job = try job(id), let state = JobState(rawValue: job["state"]?.text ?? "") else { return (.failed, nil) }
            if state.finished { return (.superseded, nil) }
            let live = try ledger.row("SELECT id FROM attempts WHERE job=? AND state IN ('admitted','starting','running')", [.text(id)])?["id"]?.text
            try ledger.run("UPDATE jobs SET state=?, revision=revision+1 WHERE id=?", [.text(live == nil ? "cancelled" : "cancelling"), .text(id)])
            if live == nil { try ledger.run("UPDATE jobs SET outcome='cancelled', ended_at=? WHERE id=?", [.real(now), .text(id)]) }
            try ledger.run("UPDATE escalations SET state='closed' WHERE job=? AND state='open'", [.text(id)])
            try journal("job.cancel", principal, id, ["attempt": live ?? NSNull()])
            return (.verified, live)
        }
    }

    /// Paused stops admission only.
    package func pause(_ id: String, _ paused: Bool, by principal: Principal) throws -> Receipt {
        try ledger.transaction {
            guard let job = try job(id), let state = JobState(rawValue: job["state"]?.text ?? "") else { return .failed }
            if paused, [.queued, .blocked].contains(state) {
                try ledger.run("UPDATE jobs SET state='paused', revision=revision+1 WHERE id=?", [.text(id)])
            } else if !paused, state == .paused {
                try ledger.run("UPDATE jobs SET state='queued', revision=revision+1 WHERE id=?", [.text(id)])
            } else {
                return .superseded
            }
            try journal(paused ? "job.paused" : "job.resumed", principal, id)
            return .verified
        }
    }

    /// Edits a job that has not finished, if `expected` is its current revision. Takes effect at the next attempt.
    package func edit(_ id: String, expected: Int64?, changes: [String: Any], by principal: Principal) throws -> (Receipt, Int64) {
        try ledger.transaction {
            guard let job = try job(id), let revision = job["revision"]?.int else { return (.failed, 0) }
            if let expected, expected != revision { return (.stale, revision) }
            if JobState(rawValue: job["state"]?.text ?? "")?.finished == true { return (.superseded, revision) }
            if let text = changes["instruction"] as? String {
                try ledger.run("UPDATE jobs SET instruction=? WHERE id=?", [.text(text), .text(id)])
            }
            if let overrides = changes["overrides"] as? [String: Any] {
                try Policy.validate(overrides)
                var merged = jsonObject(job["overrides"]?.text)
                for (key, value) in overrides { merged[key] = value }
                try ledger.run("UPDATE jobs SET overrides=? WHERE id=?", [.text(jsonText(merged)), .text(id)])
            }
            if let deadline = changes["deadline"] as? Double {
                try ledger.run("UPDATE jobs SET deadline=? WHERE id=?", [.real(deadline), .text(id)])
            }
            try ledger.run("UPDATE jobs SET revision=revision+1 WHERE id=?", [.text(id)])
            try journal("job.edited", principal, id, ["changes": changes, "revision": revision + 1])
            return (.verified, revision + 1)
        }
    }

    // MARK: Admission

    /// Admits every queued job it can. Each admission is one transaction: the attempt, the capacity hold,
    /// the environment's lock or claims, and the queued launch.
    /// With switching off, a job whose attempt was switched waits for its own account instead of moving to another.
    package func admit(accounts: [Account], reserve: [String: Double], survivors: Set<String>, switching: Bool = true) throws -> [Launch] {
        guard !readOnly else { return [] }
        let t = now
        try ledger.run("UPDATE jobs SET state='queued' WHERE state='blocked' AND (not_before IS NULL OR not_before<=?)", [.real(t)])
        var launches: [Launch] = []
        for job in try ledger.rows("SELECT * FROM jobs WHERE state='queued' AND (not_before IS NULL OR not_before<=?) ORDER BY created_at", [.real(t)]) {
            guard let id = job["id"]?.text, let scope = job["scope"]?.text else { continue }
            if let deadline = job["deadline"]?.real, deadline <= t {
                try end(job: id, .failed, outcome: "deadline passed", principal: .internal)
                continue
            }
            let environment = Environment(rawValue: job["environment"]?.text ?? "") ?? .worktree
            if let blocker = try blocked(scope: scope, environment: environment, claims: job["claims"]?.text ?? "", survivors: survivors, job: id) {
                try note(job: id, blocker)
                continue
            }
            let previous = try ledger.row("SELECT * FROM attempts WHERE job=? ORDER BY number DESC LIMIT 1", [.text(id)])
            let agents = (job["agents"]?.text ?? "").split(separator: ",").map(String.init)
            var candidates = accounts.filter { $0.background && agents.contains($0.vendor) }
            if let last = previous?["account"]?.text {
                if previous?["state"]?.text == AttemptState.switched.rawValue {
                    if !switching { candidates = candidates.filter { $0.id == last } }
                } else if let index = candidates.firstIndex(where: { $0.id == last }) {
                    candidates.insert(candidates.remove(at: index), at: 0)
                }
            }
            var chosen: (Account, Admission)?
            var reasons: [String] = []
            var wake: Double?
            for account in candidates {
                let decision = try admission(account: account, reserve: reserve)
                if decision.admit { chosen = (account, decision); break }
                reasons.append("\(account.id): \(decision.reason)")
                if let until = decision.until { wake = min(wake ?? until, until) }
            }
            guard let (account, decision) = chosen else {
                // Waiting for a reset spends neither budget.
                try ledger.run("UPDATE jobs SET state='blocked', not_before=? WHERE id=?", [wake.map { .real($0) } ?? .null, .text(id)])
                try note(job: id, candidates.isEmpty ? "no account of \(agents.joined(separator: "/")) may run background work" : reasons.joined(separator: "; "))
                continue
            }
            let (base, revision) = try policy(scope: scope)
            let policy = base.applying(jsonObject(job["overrides"]?.text))
            let number = Int(previous?["number"]?.int ?? 0) + 1
            let attempt = "\(id)-a\(number)"
            let nonce = UUID().uuidString.lowercased()
            let resume = previous.flatMap { p -> String? in
                p["account"]?.text == account.id && p["vendor"]?.text == account.vendor ? p["session"]?.text : nil
            }
            let mode = account.vendor == "claude" ? (policy.claudeMode ?? "default")
                : "\(policy.codexSandbox ?? "default")/\(policy.codexApproval ?? "default")"
            try ledger.transaction {
                try ledger.run("""
                    INSERT INTO attempts(id,job,number,account,vendor,generation,environment_path,nonce,state,continues,admitted_at,
                    policy_revision,harness_mode,basis) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                    """, [.text(attempt), .text(id), .int(Int64(number)), .text(account.id), .text(account.vendor), .int(generation),
                          .text(""), .text(nonce), .text("admitted"), previous?["id"] ?? .null, .real(t), .int(revision), .text(mode),
                          .text(jsonText(["reason": decision.reason, "windows": decision.basis]))])
                try ledger.run("UPDATE jobs SET state='running', account=?, revision=revision+1 WHERE id=?", [.text(account.id), .text(id)])
                try journal("attempt.admitted", .internal, attempt, ["job": id, "account": account.id, "nonce": nonce, "policyRevision": revision,
                                                                     "policy": policy.json, "capacity": decision.reason, "resume": resume ?? NSNull()])
            }
            launches.append(Launch(attempt: attempt, job: id, scope: scope, account: account.id, vendor: account.vendor, nonce: nonce,
                                   instruction: job["instruction"]?.text ?? "", environment: environment, number: number,
                                   policy: policy, policyRevision: revision, model: job["model"]?.text, resume: resume,
                                   previous: previous?["id"]?.text))
        }
        return launches
    }

    private func note(job: String, _ text: String) throws {
        try ledger.run("UPDATE jobs SET outcome=? WHERE id=?", [.text("waiting: " + text), .text(job)])
    }

    /// Another live attempt holding this scope's checkout, or one of these claims, blocks admission.
    private func blocked(scope: String, environment: Environment, claims: String, survivors: Set<String>, job: String) throws -> String? {
        let holders = try ledger.rows("""
            SELECT a.id, a.state, j.environment, j.claims, j.id AS job FROM attempts a JOIN jobs j ON j.id=a.job
            WHERE j.scope=? AND j.id<>?
            """, [.text(scope), .text(job)]).filter {
            AttemptState(rawValue: $0["state"]?.text ?? "")?.live == true || survivors.contains($0["id"]?.text ?? "")
        }
        let wanted = Set(claims.split(separator: ",").map(String.init))
        for holder in holders {
            let id = holder["id"]?.text ?? ""
            if environment == .checkout, holder["environment"]?.text == "checkout" { return "the checkout is held by \(id)" }
            let held = Set((holder["claims"]?.text ?? "").split(separator: ",").map(String.init))
            if let claim = wanted.intersection(held).first { return "\(claim) is held by \(id)" }
        }
        let own = try ledger.rows("SELECT id FROM attempts WHERE job=?", [.text(job)]).compactMap { $0["id"]?.text }
        if let survivor = own.first(where: survivors.contains) { return "processes of lost attempt \(survivor) remain" }
        return nil
    }

    package func admission(account: Account, reserve: [String: Double]) throws -> Admission {
        let windows = try ledger.rows("SELECT * FROM capacity WHERE account=?", [.text(account.id)]).map(Window.init)
        let latest = windows.map(\.observedAt).max() ?? 0
        let unknown = !windows.isEmpty && windows.allSatisfy { $0.used == nil && $0.state == "unknown" }
        let holds = try ledger.row("""
            SELECT count(*) AS n FROM attempts WHERE account=? AND admitted_at>? AND state IN ('admitted','starting','running')
            """, [.text(account.id), .real(latest)])?["n"]?.int ?? 0
        let interactive = try ledger.row("SELECT max(started_at) AS t FROM sessions WHERE account=? AND state='live'",
                                         [.text(account.id)])?["t"]?.real
        // Windows the provider never measured count as stale: one attempt at a time.
        let usable = unknown ? windows.map { Window(account: $0.account, name: $0.name, used: nil, resetsAt: nil,
                                                       observedAt: 0, source: $0.source, state: $0.state) } : windows
        // While a report is stale, one live probe at a time: the next may start once it ends, report or not.
        return Capacity.admit(windows: usable, holds: Int(holds), sinceStale: Int(holds), reserve: reserve,
                              interactiveSince: interactive, now: now)
    }

    /// Records a provider report. Returns the windows whose limit state changed.
    @discardableResult
    package func observe(account: String, windows: [[String: Any]], source: String) throws -> [String] {
        var changed: [String] = []
        for window in windows {
            guard let name = window["window"] as? String else { continue }
            let state = window["state"] as? String ?? "available"
            let old = try ledger.row("SELECT state FROM capacity WHERE account=? AND window=?", [.text(account), .text(name)])?["state"]?.text
            try ledger.run("""
                INSERT INTO capacity(account,window,used,resets_at,observed_at,source,state) VALUES(?,?,?,?,?,?,?)
                ON CONFLICT(account,window) DO UPDATE SET used=excluded.used, resets_at=excluded.resets_at,
                observed_at=excluded.observed_at, source=excluded.source, state=excluded.state
                """, [.text(account), .text(name), (window["used"] as? NSNumber).map { .real($0.doubleValue) } ?? .null,
                      (window["resetsAt"] as? NSNumber).map { .real($0.doubleValue) } ?? .null, .real(now), .text(source), .text(state)])
            if old != state {
                changed.append(name)
                try journal("capacity.changed", .internal, account, ["window": name, "from": old ?? NSNull(), "to": state, "source": source])
            }
        }
        return changed
    }

    // MARK: Attempt lifecycle

    package func attempt(_ id: String) throws -> Row? { try ledger.row("SELECT * FROM attempts WHERE id=?", [.text(id)]) }

    /// halcyond prepared the environment and spawned the runner.
    package func starting(_ id: String, path: String, base: String?, pid: Int32?, pidStart: Double?) throws {
        try ledger.run("UPDATE attempts SET state='starting', environment_path=?, base_commit=?, pid=?, pid_start=?, started_at=? WHERE id=? AND state='admitted'",
                       [.text(path), base.map { .text($0) } ?? .null, pid.map { .int(Int64($0)) } ?? .null,
                        pidStart.map { .real($0) } ?? .null, .real(now), .text(id)])
        try journal("attempt.starting", .internal, id, ["path": path, "base": base ?? NSNull(), "pid": pid.map { Int($0) } ?? NSNull()])
    }

    /// Running only once the runner's PID and start time and the agent's session are journaled.
    package func running(_ id: String, session: String, reported: String?, version: String?) throws {
        try ledger.run("UPDATE attempts SET state='running', session=?, reported_account=?, harness_version=? WHERE id=? AND state IN ('admitted','starting')",
                       [.text(session), reported.map { .text($0) } ?? .null, version.map { .text($0) } ?? .null, .text(id)])
        try journal("attempt.running", .internal, id, ["session": session, "reportedAccount": reported ?? NSNull(), "harnessVersion": version ?? NSNull()])
    }

    package func spool(_ id: String, offset: Int64) throws {
        try ledger.run("UPDATE attempts SET spool_offset=? WHERE id=?", [.int(offset), .text(id)])
    }

    /// Ends an attempt and moves its job on: retry within a budget, escalate, or finish.
    package func finish(_ id: String, _ outcome: AttemptState, error: String? = nil, effects: [String: Any] = [:],
                        evidence: String? = nil, uncertain: Bool = false, survivor: Int32? = nil) throws {
        try ledger.transaction {
            guard let attempt = try attempt(id), AttemptState(rawValue: attempt["state"]?.text ?? "")?.live == true,
                  let jobID = attempt["job"]?.text, let job = try job(jobID) else { return }
            var effects = effects
            if uncertain { effects["uncertain"] = true }
            try ledger.run("UPDATE attempts SET state=?, outcome=?, ended_at=?, error=?, effects=?, evidence=?, survivor=? WHERE id=?",
                           [.text(outcome.rawValue), .text(outcome.rawValue), .real(now), error.map { .text($0) } ?? .null,
                            .text(jsonText(effects)), evidence.map { .text($0) } ?? .null, survivor.map { .int(Int64($0)) } ?? .null, .text(id)])
            try journal("attempt.ended", .internal, id, ["outcome": outcome.rawValue, "error": error ?? NSNull(), "effects": effects])
            let state = JobState(rawValue: job["state"]?.text ?? "")
            if state == .cancelling || outcome == .cancelled {
                try end(job: jobID, .cancelled, outcome: "cancelled", principal: .internal)
                return
            }
            switch outcome {
            case .succeeded:
                try end(job: jobID, .succeeded, outcome: "succeeded", principal: .internal)
            case .needsInput:
                try wait(job: jobID, attempt: id, kind: "needs-input", detail: ["error": error ?? "the agent asked for input"])
            case .failed:
                let retries = Int(job["work_retries"]?.int ?? 0) + 1
                if retries > Defaults.workRetries {
                    try ledger.run("UPDATE jobs SET work_retries=? WHERE id=?", [.int(Int64(retries)), .text(jobID)])
                    try wait(job: jobID, attempt: id, kind: "work-retries-exhausted", detail: ["error": error ?? ""])
                } else {
                    try ledger.run("UPDATE jobs SET state='queued', work_retries=?, not_before=NULL, revision=revision+1 WHERE id=?",
                                   [.int(Int64(retries)), .text(jobID)])
                }
            default:
                if uncertain, job["on_uncertain"]?.text == "escalate" {
                    try wait(job: jobID, attempt: id, kind: "uncertain-effects", detail: ["outcome": outcome.rawValue, "error": error ?? ""])
                    return
                }
                let retries = Int(job["infra_retries"]?.int ?? 0) + 1
                if retries > Defaults.infraRetries {
                    try ledger.run("UPDATE jobs SET infra_retries=? WHERE id=?", [.int(Int64(retries)), .text(jobID)])
                    try wait(job: jobID, attempt: id, kind: "infrastructure-retries-exhausted", detail: ["outcome": outcome.rawValue])
                } else {
                    // A switch retries at once on another account; a full window blocks its account until the reset.
                    let delay = outcome == .switched ? 0 : Defaults.backoff(retries)
                    try ledger.run("UPDATE jobs SET state=?, infra_retries=?, not_before=?, revision=revision+1 WHERE id=?",
                                   [.text(delay > 0 ? "blocked" : "queued"), .int(Int64(retries)), .real(now + delay), .text(jobID)])
                }
            }
        }
    }

    private func end(job: String, _ state: JobState, outcome: String, principal: Principal) throws {
        try ledger.run("UPDATE jobs SET state=?, outcome=?, ended_at=?, revision=revision+1 WHERE id=?",
                       [.text(state.rawValue), .text(outcome), .real(now), .text(job)])
        try journal("job.ended", principal, job, ["state": state.rawValue, "outcome": outcome])
    }

    private func wait(job: String, attempt: String?, kind: String, detail: [String: Any]) throws {
        try ledger.run("UPDATE jobs SET state='waiting', outcome=?, revision=revision+1 WHERE id=?", [.text("waiting: " + kind), .text(job)])
        let scope = try self.job(job)?["scope"]?.text ?? ""
        _ = try escalate(job: job, attempt: attempt, session: nil, kind: kind, detail: detail, scope: scope, expires: nil)
    }

    // MARK: Escalations

    package func escalate(job: String?, attempt: String?, session: String?, kind: String, detail: [String: Any], scope: String,
                          expires: Double?, onExpiry: String = "decline", id: String? = nil) throws -> String {
        let id = id ?? newID("esc")
        let route = try policy(scope: scope).0.approvalRoute
        try ledger.run("""
            INSERT OR IGNORE INTO escalations(id,job,attempt,session,kind,detail,route,state,created_at,expires_at,on_expiry)
            VALUES(?,?,?,?,?,?,?,?,?,?,?)
            """, [.text(id), job.map { .text($0) } ?? .null, attempt.map { .text($0) } ?? .null, session.map { .text($0) } ?? .null,
                  .text(kind), .text(jsonText(detail)), .text(route), .text("open"), .real(now), expires.map { .real($0) } ?? .null, .text(onExpiry)])
        try journal("escalation.raised", .internal, id, ["kind": kind, "job": job ?? NSNull(), "attempt": attempt ?? NSNull(),
                                                         "session": session ?? NSNull(), "route": route, "detail": detail])
        return id
    }

    /// Answers an escalation. Returns the escalation row so halcyond can deliver an approval to its runner.
    package func answer(_ id: String, _ answer: String, text: String?, by principal: Principal) throws -> (Receipt, Row?) {
        try ledger.transaction {
            guard let row = try ledger.row("SELECT * FROM escalations WHERE id=?", [.text(id)]) else { return (.failed, nil) }
            guard row["state"]?.text == "open" else { return (.superseded, row) }
            let kind = row["kind"]?.text ?? ""
            let allowed: Set<String> = kind == "approval" ? ["accept", "decline", "accept-for-session"]
                : kind == "session-waiting" || kind == "delegation-blocked" ? ["dismiss"] : ["retry", "cancel", "reply"]
            guard allowed.contains(answer) else { throw LedgerError(description: "answers for \(kind): \(allowed.sorted().joined(separator: ", "))") }
            if answer == "reply", (text ?? "").isEmpty { throw LedgerError(description: "a reply needs --text") }
            try ledger.run("UPDATE escalations SET state='answered', answer=?, answered_by=? WHERE id=?",
                           [.text(text.map { "\(answer): \($0)" } ?? answer), .text(principal.id), .text(id)])
            try journal("escalation.answered", principal, id, ["answer": answer, "text": text ?? NSNull()])
            if let job = row["job"]?.text, kind != "approval" {
                switch answer {
                case "cancel": try end(job: job, .cancelled, outcome: "cancelled at escalation", principal: principal)
                case "retry":
                    try ledger.run("UPDATE jobs SET state='queued', work_retries=0, infra_retries=0, not_before=NULL, revision=revision+1 WHERE id=? AND state='waiting'", [.text(job)])
                case "reply":
                    try ledger.run("UPDATE jobs SET state='queued', instruction=?, not_before=NULL, revision=revision+1 WHERE id=? AND state='waiting'",
                                   [.text(text ?? ""), .text(job)])
                default: break
                }
            }
            return (.verified, row)
        }
    }

    /// Open approvals past their wait take the policy's expiry answer.
    package func expire() throws -> [Row] {
        let due = try ledger.rows("SELECT * FROM escalations WHERE state='open' AND expires_at IS NOT NULL AND expires_at<=?", [.real(now)])
        for row in due {
            guard let id = row["id"]?.text else { continue }
            let answer = row["on_expiry"]?.text ?? "decline"
            try ledger.run("UPDATE escalations SET state='expired', answer=?, answered_by='expiry' WHERE id=?", [.text(answer), .text(id)])
            try journal("escalation.expired", .internal, id, ["answer": answer])
        }
        return due
    }

    // MARK: Responsibilities

    /// Creates a standing producer of jobs. A cron trigger fires on its schedule; any trigger can fire by hand.
    package func responsibility(scope: String, trigger: String, zone: String, instruction: String, agents: [String], environment: Environment,
                                overlap: String, catchup: Double, jitter: Double, claims: [String], overrides: [String: Any],
                                by principal: Principal) throws -> String {
        if trigger != "manual" { _ = try Cron(trigger, zone: zone) }
        guard ["skip", "buffer", "cancel", "allow"].contains(overlap) else { throw LedgerError(description: "overlap is skip, buffer, cancel or allow") }
        try Policy.validate(overrides)
        let id = newID("resp")
        try ledger.run("""
            INSERT INTO responsibilities(id,scope,trigger,zone,instruction,agents,environment,overlap,catchup,jitter,overrides,claims,
            principal,delegation,created_at,last_nominal) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            """, [.text(id), .text(scope), .text(trigger), .text(zone), .text(instruction), .text(agents.joined(separator: ",")),
                  .text(environment.rawValue), .text(overlap), .real(catchup), .real(jitter), .text(jsonText(overrides)),
                  .text(claims.joined(separator: ",")), .text(principal.id), principal.delegation.map { .text($0) } ?? .null,
                  .real(now), .real(now)])
        try journal("responsibility.created", principal, id, ["scope": scope, "trigger": trigger, "zone": zone, "instruction": instruction])
        return id
    }

    /// Fires responsibilities that are due. Each fire is recorded as `id@nominal` before dispatch, so it happens once.
    package func fireDue() throws -> [String] {
        var jobs: [String] = []
        for row in try ledger.rows("SELECT * FROM responsibilities WHERE removed=0 AND paused=0 AND trigger<>'manual'") {
            guard let id = row["id"]?.text, let cron = try? Cron(row["trigger"]?.text ?? "", zone: row["zone"]?.text ?? "UTC") else { continue }
            var nominal = row["last_nominal"]?.real ?? now
            let offset = jitterOffset(id, row["jitter"]?.real ?? 0)
            while let next = cron.next(after: Date(timeIntervalSince1970: nominal))?.timeIntervalSince1970, next + offset <= now {
                nominal = next
                let late = now - (next + offset) > max(row["catchup"]?.real ?? 0, 300)
                if let job = try fire(row, nominal: next, missed: late) { jobs.append(job) }
            }
            try ledger.run("UPDATE responsibilities SET last_nominal=? WHERE id=?", [.real(nominal), .text(id)])
        }
        return jobs
    }

    /// Fires one responsibility, by hand or on schedule.
    package func fire(_ id: String, by principal: Principal) throws -> (Receipt, String?) {
        guard let row = try ledger.row("SELECT * FROM responsibilities WHERE id=? AND removed=0", [.text(id)]) else { return (.failed, nil) }
        if let reason = try authorize(principal, .submit, scope: row["scope"]?.text) { throw LedgerError(description: reason) }
        let job = try fire(row, nominal: now, missed: false, manual: principal)
        return (job == nil ? .denied : .admitted, job)
    }

    private func fire(_ row: Row, nominal: Double, missed: Bool, manual: Principal? = nil) throws -> String? {
        guard let id = row["id"]?.text, let scope = row["scope"]?.text else { return nil }
        let key = "\(id)@\(Int64(nominal))"
        guard try ledger.run("INSERT OR IGNORE INTO fires(responsibility,nominal,outcome) VALUES(?,?,?)",
                             [.text(id), .real(nominal), .text("dispatching")]) == 1 else { return nil }
        func record(_ outcome: String, job: String? = nil) throws {
            try ledger.run("UPDATE fires SET outcome=?, job=? WHERE responsibility=? AND nominal=?",
                           [.text(outcome), job.map { .text($0) } ?? .null, .text(id), .real(nominal)])
            try journal("responsibility.fired", manual ?? .internal, key, ["outcome": outcome, "job": job ?? NSNull()])
        }
        if missed { try record("missed: past the catch-up window"); return nil }
        // Act on the creator's delegation, checked again now.
        let creator = row["principal"]?.text ?? "owner"
        var actor = Principal.owner
        if creator != "owner" {
            let delegation = try ledger.row("SELECT * FROM delegations WHERE id=?", [row["delegation"] ?? .null])
            actor = Principal(id: creator, method: .internalTrigger, delegation: delegation?["id"]?.text, revision: delegation?["revision"]?.int, attempt: nil)
            if let reason = try authorize(actor, .submit, scope: scope) {
                try record("blocked: \(reason)")
                _ = try escalate(job: nil, attempt: nil, session: nil, kind: "delegation-blocked", detail: ["responsibility": id, "reason": reason],
                                 scope: scope, expires: nil)
                return nil
            }
        }
        let open = try ledger.rows("SELECT id, state FROM jobs WHERE origin LIKE ? AND state NOT IN ('succeeded','failed','cancelled')",
                                   [.text("responsibility:\(id)@%")])
        switch row["overlap"]?.text ?? "skip" {
        case "skip" where !open.isEmpty: try record("skipped: \(open[0]["id"]?.text ?? "") has not finished"); return nil
        case "buffer" where open.contains { $0["state"]?.text == "queued" || $0["state"]?.text == "blocked" }:
            try record("skipped: one fire is already buffered"); return nil
        case "cancel": for job in open { _ = try cancel(job["id"]?.text ?? "", by: actor) }
        default: break
        }
        let (_, job) = try submit(scope: scope, agents: (row["agents"]?.text ?? "claude").split(separator: ",").map(String.init),
                                  environment: Environment(rawValue: row["environment"]?.text ?? "") ?? .worktree,
                                  instruction: row["instruction"]?.text ?? "",
                                  claims: (row["claims"]?.text ?? "").split(separator: ",").map(String.init),
                                  overrides: jsonObject(row["overrides"]?.text), reason: manual == nil ? "scheduled" : "fired by hand",
                                  origin: "responsibility:\(key)", idempotency: "fire:\(key)", by: actor)
        try record("dispatched", job: job)
        return job
    }

    private func jitterOffset(_ id: String, _ jitter: Double) -> Double {
        guard jitter > 0 else { return 0 }
        let hash = id.utf8.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        return Double(hash % UInt64(jitter * 1000)) / 1000
    }

    // MARK: Waking

    /// The next time anything is due: fires, backoffs, expiries, resets, start timeouts and deadlines.
    package func nextWake() throws -> Double? {
        var times: [Double] = []
        for row in try ledger.rows("SELECT * FROM responsibilities WHERE removed=0 AND paused=0 AND trigger<>'manual'") {
            if let cron = try? Cron(row["trigger"]?.text ?? "", zone: row["zone"]?.text ?? "UTC"),
               let next = cron.next(after: Date(timeIntervalSince1970: row["last_nominal"]?.real ?? now)) {
                times.append(next.timeIntervalSince1970 + jitterOffset(row["id"]?.text ?? "", row["jitter"]?.real ?? 0))
            }
        }
        let queries = ["SELECT min(not_before) AS t FROM jobs WHERE state IN ('blocked','queued')",
                       "SELECT min(deadline) AS t FROM jobs WHERE state NOT IN ('succeeded','failed','cancelled')",
                       "SELECT min(expires_at) AS t FROM escalations WHERE state='open'",
                       "SELECT min(admitted_at) + \(Defaults.startTimeout) AS t FROM attempts WHERE state IN ('admitted','starting')"]
        for query in queries { if let t = try ledger.row(query)?["t"]?.real { times.append(t) } }
        return times.min()
    }

    /// Attempts that never reached running within the start timeout.
    package func overdue() throws -> [String] {
        try ledger.rows("SELECT id FROM attempts WHERE state IN ('admitted','starting') AND admitted_at<=?",
                        [.real(now - Defaults.startTimeout)]).compactMap { $0["id"]?.text }
    }

    /// After a restore: unfinished attempts are lost with uncertain effects, and the generation goes up.
    package func restored(sameMachine: Bool) throws {
        try ledger.transaction {
            if !sameMachine { try ledger.setMeta("readonly", "1") }
            try ledger.setMeta("generation", String(generation + 1))
            try ledger.setMeta("epoch", UUID().uuidString.lowercased())
            try journal("ledger.restored", .owner, machine, ["generation": generation, "sameMachine": sameMachine])
        }
        if sameMachine {
            for row in try ledger.rows("SELECT id FROM attempts WHERE state IN ('admitted','starting','running')") {
                try finish(row["id"]?.text ?? "", .lost, error: "restored from a snapshot", uncertain: true)
            }
        }
    }
}

extension Principal {
    package static let `internal` = Principal(id: "halcyond", method: .internalTrigger, delegation: nil, revision: nil, attempt: nil)
}
