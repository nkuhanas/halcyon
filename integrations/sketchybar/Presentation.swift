import Foundation
import SystemMeters

// SketchyBar remains the existing publisher and the fallback. Its workspace
// controller already updates when hidden. The sleep callback needs that same
// scheduling policy during the trial so the existing assertion owner survives.
package struct Presentation {
    enum Step { case read, hide, readBar, showOnly, readSleep, restoreSleep }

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
        let controller = worker.type == "item" && worker.geometry.drawing == "off"
            && worker.scripting.script == profile.plugins + "/workspaces.sh"
            && worker.scripting.click_script == "(null)" && worker.scripting.update_freq == 2
            && worker.scripting.updates == "on" && worker.scripting.update_mask == 655_372
        let valid = originalSleep(sleep) && controller && bar.position == "top" && bar.height == 34 && bar.drawing == "on"
            && bar.items == expected && ["when_shown", "on"].contains(sleep.scripting.updates)
        return State(hidden: bar.hidden == "on", sleepAlways: sleep.scripting.updates == "on",
                     qualified: valid)
    }

    private func originalSleep(_ sleep: Plugin) -> Bool {
        let root = String(profile.plugins.dropLast("/plugins".count))
        return sleep.name == "sleep" && sleep.type == "item" && sleep.geometry.drawing == "on"
            && sleep.scripting.script == profile.plugins + "/sleep.sh"
            && sleep.scripting.click_script == "/bin/bash \"\(root)/../scripts/sleep-mode.sh\" toggle"
            && sleep.scripting.update_freq == 5 && sleep.scripting.update_mask == 278_536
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

    // Restoration cannot depend on a multi-item query. A configuration
    // reload may have removed either plugin. First give back the screen,
    // then relinquish the timer only if its exact callback still exists.
    package func restore() throws {
        func fetch<T: Decodable>(_ type: T.Type, _ step: Step) throws -> T {
            guard let value = try? JSONDecoder().decode(type, from: client.perform(.presentation(step)))
            else { throw BarError.recovery }
            return value
        }
        var bar = try fetch(Bar.self, .readBar)
        if bar.hidden == "on" {
            _ = try fetch(Bar.self, .showOnly)
            bar = try fetch(Bar.self, .readBar)
        }
        guard bar.hidden == "off" else { throw BarError.recovery }
        guard bar.items.contains("sleep") else { return }
        let sleep = try fetch(Plugin.self, .readSleep)
        guard originalSleep(sleep), sleep.scripting.updates == "on" else { return }
        _ = try fetch(Plugin.self, .restoreSleep)
        let after = try fetch(Plugin.self, .readSleep)
        guard !originalSleep(after) || after.scripting.updates != "on" else { throw BarError.recovery }
    }
}
