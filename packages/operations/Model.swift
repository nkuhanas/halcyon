import Foundation

/// The operation catalog shared by the CLI, the Mac UI and agents (HAL-08).
package enum OperationKind: String, CaseIterable, Sendable {
    case observe, submit, edit, pause, cancel, open, schedule, answer, policy
    // Owner only, never delegated.
    case delegate, decide, login
    // Owner only unless explicitly delegated.
    case enroll, install, context, pauseAll = "pause-all"

    package var delegable: Bool { ![.delegate, .decide, .login].contains(self) }
}

/// Who issued a command and how halcyond identified them.
package struct Principal: Equatable, Sendable {
    package enum Method: String, Sendable { case owner = "cli", runner = "runner-process-tree", key = "enrolled-key", internalTrigger = "trigger" }
    package let id: String
    package let method: Method
    /// The delegation and revision this principal acts on, when it is not the owner.
    package let delegation: String?
    package let revision: Int64?
    package let attempt: String?

    package static let owner = Principal(id: "owner", method: .owner, delegation: nil, revision: nil, attempt: nil)
    package init(id: String, method: Method, delegation: String?, revision: Int64?, attempt: String?) {
        self.id = id
        self.method = method
        self.delegation = delegation
        self.revision = revision
        self.attempt = attempt
    }
    package var isOwner: Bool { id == "owner" }
    package var record: [String: Any] {
        var out: [String: Any] = ["id": id, "identifiedBy": method.rawValue]
        if let delegation { out["delegation"] = delegation }
        if let revision { out["revision"] = revision }
        if let attempt { out["grant"] = "attempt:\(attempt)" }
        return out
    }
}

/// Receipt states from P0-04.
package enum Receipt: String, CaseIterable, Sendable { case admitted, verified, denied, stale, superseded, failed, uncertain }

package enum JobState: String, Sendable {
    case blocked, queued, running, waiting, paused, cancelling, succeeded, failed, cancelled
    package var finished: Bool { [.succeeded, .failed, .cancelled].contains(self) }
}

package enum AttemptState: String, Sendable {
    case admitted, starting, running
    case succeeded, failed, needsInput = "needs-input", switched, cancelled, lost, launchFailed = "launch-failed",
         startTimeout = "start-timeout"

    package var live: Bool { [.admitted, .starting, .running].contains(self) }
    /// Lost, launch failed, start timeout and switched spend the infrastructure budget.
    package var infrastructure: Bool { [.lost, .launchFailed, .startTimeout, .switched].contains(self) }
}

package enum Environment: String, Sendable { case worktree, checkout, host }

package enum Defaults {
    package static let workRetries = 3
    package static let infraRetries = 5
    package static let approvalWait: Double = 24 * 3600
    package static let startTimeout: Double = 120
    package static let staleAfter: Double = 600
    package static let retention: Double = 365 * 24 * 3600
    package static let reserve: [String: Double] = ["five-hour": 70, "weekly": 80]

    /// 30 s doubling to 30 min.
    package static func backoff(_ retries: Int) -> Double { min(30 * pow(2, Double(max(0, retries - 1))), 1800) }
}

/// A scope's operating policy: harness mode, approvals and credential routes, with a revision.
package struct Policy: Equatable, Sendable {
    package var claudeMode: String?
    package var codexSandbox: String?
    package var codexApproval: String?
    package var approvalRoute = "owner"
    package var approvalWait = Defaults.approvalWait
    package var onExpiry = "decline"
    package var routes: [String] = []

    package init() {}

    package init(_ json: [String: Any]) {
        claudeMode = json["claudeMode"] as? String
        codexSandbox = json["codexSandbox"] as? String
        codexApproval = json["codexApproval"] as? String
        approvalRoute = json["approvalRoute"] as? String ?? approvalRoute
        approvalWait = (json["approvalWait"] as? NSNumber)?.doubleValue ?? approvalWait
        onExpiry = json["onExpiry"] as? String ?? onExpiry
        routes = json["routes"] as? [String] ?? routes
    }

    package var json: [String: Any] {
        var out: [String: Any] = ["approvalRoute": approvalRoute, "approvalWait": approvalWait, "onExpiry": onExpiry, "routes": routes]
        if let claudeMode { out["claudeMode"] = claudeMode }
        if let codexSandbox { out["codexSandbox"] = codexSandbox }
        if let codexApproval { out["codexApproval"] = codexApproval }
        return out
    }

    /// Jobs and responsibilities may override any part.
    package func applying(_ overrides: [String: Any]) -> Policy {
        var merged = json
        for (key, value) in overrides { merged[key] = value }
        return Policy(merged)
    }

    package static let keys: Set = ["claudeMode", "codexSandbox", "codexApproval", "approvalRoute", "approvalWait", "onExpiry", "routes"]
    package static let claudeModes: Set = ["default", "acceptEdits", "plan", "bypassPermissions", "dontAsk", "auto"]
    package static let codexSandboxes: Set = ["read-only", "workspace-write", "danger-full-access"]
    package static let codexApprovals: Set = ["untrusted", "on-failure", "on-request", "never"]

    package static func validate(_ overrides: [String: Any]) throws {
        for (key, value) in overrides {
            guard keys.contains(key) else { throw LedgerError(description: "unknown policy field \(key)") }
            let text = value as? String
            switch key {
            case "claudeMode": guard let text, claudeModes.contains(text) else { throw LedgerError(description: "claudeMode is one of \(claudeModes.sorted())") }
            case "codexSandbox": guard let text, codexSandboxes.contains(text) else { throw LedgerError(description: "codexSandbox is one of \(codexSandboxes.sorted())") }
            case "codexApproval": guard let text, codexApprovals.contains(text) else { throw LedgerError(description: "codexApproval is one of \(codexApprovals.sorted())") }
            case "onExpiry": guard text == "decline" || text == "accept" else { throw LedgerError(description: "onExpiry is decline or accept") }
            case "approvalWait": guard (value as? NSNumber).map({ $0.doubleValue > 0 }) == true else { throw LedgerError(description: "approvalWait is seconds") }
            case "routes": guard value is [String] else { throw LedgerError(description: "routes is a list of route names") }
            default: guard text != nil else { throw LedgerError(description: "\(key) is text") }
            }
        }
    }
}

/// An account in a Context, as its settings file lists it. Holds no secret.
package struct Account: Equatable, Sendable {
    package let id, vendor, kind: String
    /// nil means the vendor's default home: the variable stays unset.
    package let home: String?
    package let background: Bool

    package init(id: String, vendor: String, kind: String, home: String?, background: Bool) {
        self.id = id
        self.vendor = vendor
        self.kind = kind
        self.home = home
        self.background = background
    }

    package init?(_ json: [String: Any]) {
        guard let id = json["id"] as? String, let vendor = json["vendor"] as? String, let kind = json["kind"] as? String else { return nil }
        self.init(id: id, vendor: vendor, kind: kind, home: json["home"] as? String, background: json["background"] as? Bool ?? true)
    }

    /// The variables that point the agent at this account's home.
    package func variables(expanding home: String) -> [String: String] {
        guard let path = self.home.map({ $0.hasPrefix("~/") ? home + $0.dropFirst(1) : $0 }) else { return [:] }
        switch vendor {
        case "claude": return ["CLAUDE_CONFIG_DIR": path]
        case "codex": return ["CODEX_HOME": path]
        default: return [:]
        }
    }

    /// The folder where the vendor keeps transcripts for this account.
    package func folder(home: String) -> String {
        if let custom = self.home { return custom.hasPrefix("~/") ? home + custom.dropFirst(1) : custom }
        return home + (vendor == "codex" ? "/.codex" : "/.claude")
    }

    /// Whether a source the harness reported matches the routed kind. nil when the harness reports nothing.
    package func matches(reported: String?) -> Bool? {
        guard let reported else { return nil }
        switch (vendor, kind) {
        case ("claude", "subscription"): return reported == "none"
        case ("claude", "api-key"): return ["ANTHROPIC_API_KEY", "apiKeyHelper", "/login managed key"].contains(reported)
        case ("codex", "subscription"): return reported == "chatgpt"
        case ("codex", "api-key"): return reported == "apiKey"
        default: return nil
        }
    }

    package static let vendors: Set = ["claude", "codex"]
    package static let kinds: Set = ["subscription", "api-key"]
}

/// JSON text for any value. Invalid values become null: JSONSerialization raises an exception `try?` cannot catch.
package func jsonText(_ value: Any) -> String {
    guard JSONSerialization.isValidJSONObject([value]) else { return "null" }
    return String(decoding: (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed])) ?? Data("null".utf8),
                  as: UTF8.self)
}

package func jsonObject(_ text: String?) -> [String: Any] {
    guard let text, let data = text.data(using: .utf8) else { return [:] }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
}

package func newID(_ prefix: String) -> String {
    prefix + "-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(10)
}
