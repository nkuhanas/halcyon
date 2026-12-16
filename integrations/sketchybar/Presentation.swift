import Foundation
import SystemMeters

// SketchyBar remains the existing publisher and the fallback. Its workspace
// controller already updates when hidden. The sleep callback needs that same
// scheduling policy during the trial so the existing assertion owner survives.
package struct Presentation {
    enum Step { case read, hide, restore, showOnly, restoreSleep }

    private struct Bar: Decodable {
        let position, hidden, drawing: String
        let height: Int
        let items: [String]
    }
    private struct Plugin: Decodable {
        let name, type: String
        let geometry: BarItem.Geometry
        let scripting: BarItem.Script
    }
    package struct State: Equatable {
        package let hidden: Bool
        package let sleepAlways: Bool
        package let qualified: Bool
        fileprivate let originalSleep: Bool
        package var original: Bool { qualified && !hidden && !sleepAlways }
        package var handedOff: Bool { qualified && hidden && sleepAlways }
    }

    private let client: any BarExchange
    private let profile: Profile
    package init(client: any BarExchange, profile: Profile) {
        self.client = client
        self.profile = profile
    }

    private func exchange(_ change: Step) throws -> State {
        let replies = try Replies.frames(client.perform(.presentation(change)), count: 3)
        let decoder = JSONDecoder()
        guard let bar = try? decoder.decode(Bar.self, from: replies[0]),
              let sleep = try? decoder.decode(Plugin.self, from: replies[1]),
              let worker = try? decoder.decode(Plugin.self, from: replies[2]),
              ["off", "on"].contains(bar.hidden), sleep.name == "sleep", worker.name == "workspace.controller"
        else { throw BarError.invalid }
        let expected = ["cpu", "memory", "gpu", "disk", "volume", "network", "vpn", "clock", "battery", "sleep",
                        "workspace.controller"] + (1...20).reversed().map { "workspace.\($0)" }
        let root = String(profile.plugins.dropLast("/plugins".count))
        let validSleep = sleep.type == "item" && sleep.geometry.drawing == "on"
            && sleep.scripting.script == profile.plugins + "/sleep.sh"
            && sleep.scripting.click_script == "/bin/bash \"\(root)/../scripts/sleep-mode.sh\" toggle"
            && sleep.scripting.update_freq == 5 && sleep.scripting.update_mask == 278_536
        let controller = worker.type == "item" && worker.geometry.drawing == "off"
            && worker.scripting.script == profile.plugins + "/workspaces.sh"
            && worker.scripting.click_script == "(null)" && worker.scripting.update_freq == 2
            && worker.scripting.updates == "on" && worker.scripting.update_mask == 655_372
        let valid = validSleep && controller && bar.position == "top" && bar.height == 34 && bar.drawing == "on"
            && bar.items == expected && ["when_shown", "on"].contains(sleep.scripting.updates)
        return State(hidden: bar.hidden == "on", sleepAlways: sleep.scripting.updates == "on",
                     qualified: valid, originalSleep: validSleep)
    }

    package func read() throws -> State { try exchange(.read) }

    // An active five-meter trial would lose its only visible timer. Retire it
    // before hiding anything and leave original callbacks ready for handback.
    // Keep the callback lock until the visibility switch is read back. A
    // concurrent trial must see either a visible bar or a refusal to enroll.
    package func withOriginalMeters(_ body: () throws -> Void) throws {
        guard try read().original else { throw BarError.mismatch }
        let storage = try TrialStorage(profile, waiting: true)
        defer { withExtendedLifetime(storage) {} }
        let handoff = Handoff(profile: profile, client: client, now: { SketchyBar.now })
        let items = try handoff.read()
        if items.allSatisfy({ profile.matches($0) }) { return try body() }
        guard let trial = storage.read()?.trial, items.allSatisfy({ profile.matches($0, trial: trial) }) else {
            throw BarError.mismatch
        }
        storage.disarm(trial)
        try handoff.restore(only: trial)
        storage.forget(trial)
        try body()
    }

    // Caller holds the unique presentation lease and has made its recovery
    // record durable before the first write. Never retry the forward change.
    package func begin(_ claim: () throws -> Void) throws {
        guard try read().original else { throw BarError.mismatch }
        try claim()
        do {
            guard try exchange(.hide).handedOff, try read().handedOff else { throw BarError.failed }
        } catch {
            try restore()
            throw BarError.rolledBack
        }
    }

    // Caller has verified ownership of the recovery record. If a user reload
    // or edit has intervened, do not reinstall items or rewrite their scripts.
    package func restore() throws {
        let state = try read()
        let restoreSleep = state.originalSleep && state.sleepAlways
        if state.hidden {
            _ = try exchange(restoreSleep ? .restore : .showOnly)
        } else if restoreSleep {
            _ = try exchange(.restoreSleep)
        }
        let after = try read()
        guard !after.hidden, !(after.originalSleep && after.sleepAlways) else { throw BarError.recovery }
    }
}
