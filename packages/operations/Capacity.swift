import Foundation

/// One provider window as last reported.
package struct Window: Equatable, Sendable {
    package let account, name: String
    package let used: Double?
    package let resetsAt: Double?
    package let observedAt: Double
    package let source, state: String

    package init(account: String, name: String, used: Double?, resetsAt: Double?, observedAt: Double, source: String, state: String) {
        self.account = account
        self.name = name
        self.used = used
        self.resetsAt = resetsAt
        self.observedAt = observedAt
        self.source = source
        self.state = state
    }

    init(_ row: Row) {
        self.init(account: row["account"]?.text ?? "", name: row["window"]?.text ?? "", used: row["used"]?.real,
                  resetsAt: row["resets_at"]?.real, observedAt: row["observed_at"]?.real ?? 0,
                  source: row["source"]?.text ?? "", state: row["state"]?.text ?? "unknown")
    }

    /// Windows named by the provider's length, so the reserve applies by kind.
    package static func name(minutes: Double?) -> String {
        guard let minutes else { return "window" }
        if minutes <= 6 * 60 { return "five-hour" }
        if minutes >= 6 * 24 * 60 { return "weekly" }
        return "\(Int(minutes))m"
    }

    package static let states: Set = ["available", "warning", "throttled", "exhausted", "spend-capped", "sign-in-failed", "unknown"]
}

/// What admission decided for one account, and what it was based on.
package struct Admission {
    package let admit: Bool
    package let reason: String
    /// The earliest time to look again, when a window is full until its reset.
    package let until: Double?
    package let basis: [[String: Any]]
}

package enum Capacity {
    /// shortcut: a fixed estimate per attempt; calibrate from finished attempts' reported usage once history exists.
    package static let estimate: [String: Double] = ["five-hour": 5, "weekly": 1]

    /// Background admission for one account: every window must stay at or under its cap minus the reserve.
    /// A stale report allows one background attempt, whose first report refreshes it.
    package static func admit(windows: [Window], holds: Int, sinceStale: Int, reserve: [String: Double],
                              interactiveSince: Double?, now: Double) -> Admission {
        var basis: [[String: Any]] = []
        var stale = windows.isEmpty
        for window in windows {
            let age = now - window.observedAt
            var entry: [String: Any] = ["window": window.name, "state": window.state, "source": window.source, "age": Int(age)]
            if let used = window.used { entry["used"] = used }
            if let reset = window.resetsAt { entry["resetsAt"] = reset }
            basis.append(entry)
            if ["exhausted", "throttled", "spend-capped"].contains(window.state), let reset = window.resetsAt, reset > now {
                return Admission(admit: false, reason: "\(window.name) \(window.state) until reset", until: reset, basis: basis)
            }
            if window.state == "sign-in-failed" {
                return Admission(admit: false, reason: "sign-in failed", until: nil, basis: basis)
            }
            if age > Defaults.staleAfter || (interactiveSince.map { $0 > window.observedAt } ?? false) { stale = true; continue }
            if window.state == "warning" {
                return Admission(admit: false, reason: "\(window.name) warning: parked", until: now + Defaults.staleAfter, basis: basis)
            }
            if let used = window.used {
                let cap = reserve[window.name] ?? 100
                let projected = used + Double(holds + 1) * (estimate[window.name] ?? 2)
                if projected > cap {
                    return Admission(admit: false, reason: "\(window.name) at \(Int(used))%, reserve stops at \(Int(cap))%",
                                     until: window.resetsAt ?? now + Defaults.staleAfter, basis: basis)
                }
            }
        }
        if stale {
            return sinceStale == 0
                ? Admission(admit: true, reason: "report stale or missing: one probe attempt", until: nil, basis: basis)
                : Admission(admit: false, reason: "report stale: waiting for the probe attempt's report", until: now + 60, basis: basis)
        }
        return Admission(admit: true, reason: "within reserve", until: nil, basis: basis)
    }
}
