import Foundation
import SystemMeters

// The transport accepts a closed request. All values on the wire come from
// Meter, a measured Label or a validated Profile, never a query string.
package struct BarRequest {
    package let arguments: [String]
    fileprivate let names: [Meter]

    fileprivate init(changes: [String], reading names: [Meter]) {
        self.names = names
        arguments = changes + names.flatMap { ["--query", $0.rawValue] }
    }
}

package protocol BarExchange {
    func perform(_ request: BarRequest) throws -> Data
}

package struct Handoff {
    package let profile: Profile
    private let client: any BarExchange
    private let now: () -> UInt64

    package init(profile: Profile, client: any BarExchange, now: @escaping () -> UInt64) {
        self.profile = profile
        self.client = client
        self.now = now
    }

    private func send(_ changes: [String], reading names: [Meter] = Meter.allCases) throws -> [BarItem] {
        let request = BarRequest(changes: changes, reading: names)
        return try Replies.decode(client.perform(request), expecting: request.names)
    }

    package func read() throws -> [BarItem] { try send([]) }

    // Claim callbacks first with every original timer still active. Ignoring a
    // script property must never leave that predecessor silently disabled.
    @discardableResult
    package func start(_ trial: Trial, labels: [Meter: Label]) throws -> [BarItem] {
        guard labels.count == Meter.allCases.count, labels.values.allSatisfy(\.available) else {
            throw BarError.unready
        }
        let previous = try read()
        guard previous.allSatisfy({ profile.matches($0) }) else { throw BarError.mismatch }
        let callbacks = Meter.allCases.reversed().flatMap {
            ["--set", $0.rawValue, "script=" + profile.callback(trial)]
        }
        var changes: [String] = []
        for meter in Meter.allCases.reversed() {
            guard let label = labels[meter] else { throw BarError.unready }
            changes += ["--set", meter.rawValue, "update_freq=\(meter.trialInterval)",
                        "label=" + label.text, "label.color=" + label.color.rawValue]
        }
        guard trial.live(at: now()) else { throw BarError.timeout }
        do {
            let claimed = try send(callbacks)
            guard claimed.allSatisfy({ profile.matches($0, trial: trial, originalRate: true) }),
                  trial.live(at: now()) else { throw BarError.mismatch }
            let items = try send(changes)
            try verify(items, trial: trial, labels: labels)
            return items
        } catch {
            // An error can follow a partial write. Always resurvey even if
            // the transport supplied no response. Never retry the takeover.
            do { try restore(only: trial) } catch { throw BarError.recovery }
            throw BarError.rolledBack
        }
    }

    // Called only while holding the trial lock, including the final query,
    // issue and readback. A late callback cannot reacquire a released meter.
    @discardableResult
    package func publish(_ labels: [Meter: Label], for trial: Trial) throws -> [BarItem] {
        let current = try read()
        guard current.allSatisfy({ profile.matches($0, trial: trial) }) else { throw BarError.mismatch }
        var changes: [String] = []
        for item in current {
            if let label = labels[item.name], !item.label.matches(label) {
                changes += ["--set", item.name.rawValue, "label=" + label.text, "label.color=" + label.color.rawValue]
            }
        }
        guard trial.live(at: now()) else { throw BarError.timeout }
        if changes.isEmpty { return current }
        let items = try send(changes)
        try verify(items, trial: trial, labels: labels)
        return items
    }

    private func verify(_ items: [BarItem], trial: Trial, labels: [Meter: Label]) throws {
        for item in items {
            guard profile.matches(item, trial: trial) else { throw BarError.mismatch }
            if let label = labels[item.name], !item.label.matches(label) { throw BarError.failed }
        }
    }

    // Only relinquish fields this specific trial owns. Never reinstall a
    // removed item, invoke the old scripts, overwrite a new script or touch
    // a click action. Fresh labels return on the original schedules.
    package func restore(only trial: Trial? = nil) throws {
        let items: [BarItem]
        do {
            items = try read()
        } catch {
            // A missing item may spoil the batch. Rescue its surviving peers
            // independently, without claiming a complete restoration.
            for name in Meter.allCases {
                if let single = try? send([], reading: [name]) {
                    try? release(single, only: trial)
                }
            }
            throw BarError.recovery
        }
        try release(items, only: trial)
    }

    private func release(_ items: [BarItem], only trial: Trial?) throws {
        func owned(_ item: BarItem) -> Bool {
            guard let owner = profile.owner(item.scripting.script) else { return false }
            return trial == nil || owner == trial
        }

        // Keep our callback until each timer is confirmed. An interrupted
        // restore can safely resume, including after the ledger was lost.
        var rates: [String] = []
        for item in items where owned(item) {
            let name = item.name
            if item.scripting.update_freq == name.trialInterval, name.originalInterval != name.trialInterval {
                rates += ["--set", name.rawValue, "update_freq=\(name.originalInterval)"]
            }
        }
        let names = items.map(\.name)
        let timed = rates.isEmpty ? items : try send(rates, reading: names)
        var changes: [String] = []
        for item in timed where owned(item) {
            let name = item.name
            if item.scripting.update_freq == name.trialInterval, name.originalInterval != name.trialInterval {
                throw BarError.recovery
            }
            changes += ["--set", name.rawValue, "script=" + profile.original(name)]
        }
        let after = changes.isEmpty ? timed : try send(changes, reading: names)
        guard after.allSatisfy({ profile.matches($0) }) else { throw BarError.mismatch }
    }
}
extension BarRequest {
    static func presentation(_ change: Presentation.Step) -> Self {
        let status = ["--query", "bar", "--query", "sleep", "--query", "workspace.controller"]
        let args: [String] = switch change {
        case .read: status
        case .hide: ["--set", "sleep", "updates=on", "--bar", "hidden=on"] + status
        case .readBar: ["--query", "bar"]
        case .showOnly: ["--bar", "hidden=off", "--query", "bar"]
        case .readSleep: ["--query", "sleep"]
        case .restoreSleep: ["--set", "sleep", "updates=when_shown", "--query", "sleep"]
        }
        return Self(changes: args, reading: [])
    }
}
