import BarTrial
import Darwin
import Foundation
import SystemMeters

private struct Status: Encodable {
    struct Row: Encodable {
        let name: Meter
        let source: String
        let label: String?
    }
    let meters: [Row]
    let secondsRemaining: UInt64?
    let callbacks: UInt64?
    let ageMs: UInt64?

    init(_ items: [BarItem], profile: Profile, pulse: Pulse?, now: UInt64) {
        meters = items.map { item in
            let source: String
            if profile.matches(item) { source = "Original" }
            else if let trial = profile.owner(item.scripting.script), profile.matches(item, trial: trial) {
                source = "Halcyon"
            } else { source = "Changed" }
            let label = item.label.value
            return Row(name: item.name, source: source,
                       label: source == "Changed" || label.contains(where: \.isNewline) ? nil : label)
        }
        if let trial = items.first.flatMap({ profile.owner($0.scripting.script) }),
           items.allSatisfy({ profile.matches($0, trial: trial) }) {
            secondsRemaining = now < trial.end ? (trial.end - now) / 1_000_000_000 : 0
            callbacks = pulse?.trial == trial && pulse?.armed == true ? pulse?.count : nil
            if let pulse, pulse.armed, pulse.trial == trial, pulse.sampled <= now {
                ageMs = (now - pulse.sampled) / 1_000_000
            } else { ageMs = nil }
        } else {
            callbacks = nil
            secondsRemaining = nil
            ageMs = nil
        }
    }

    func show() {
        for row in meters { print("\(row.source)  \(row.label ?? row.name.rawValue)") }
        if let secondsRemaining {
            print("Temporary · up to \((secondsRemaining + 59) / 60) min remaining. Restore with tools/meters.sh stop")
            if let callbacks, let ageMs {
                let noun = callbacks == 1 ? "update" : "updates"
                print("\(callbacks) confirmed \(noun) · last sample \(ageMs) ms ago")
                if ageMs > 8_000 { print("Stale callback. Inspect the bar or restore the original scripts.") }
            } else { print("Callback freshness unknown. Check again or restore the original scripts.") }
        } else if meters.contains(where: { $0.source != "Original" }) {
            print("Mixed ownership. Stop releases only Halcyon's callbacks.")
        } else {
            print("The five original callbacks are in place.")
        }
    }
}

@main
enum Meters {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        // A bar invocation inherits the bar's disposition for child exits.
        // Our own bounded CLI child must remain waitable.
        signal(SIGCHLD, SIG_DFL)
        do {
            try run(args)
        } catch {
            if args.first != "pulse" {
                let message = (error as? BarError)?.description ?? "Meter operation failed. Inspect tools/meters.sh status."
                FileHandle.standardError.write(Data((message + "\n").utf8))
            }
            exit(1)
        }
    }

    private static func json<T: Encodable>(_ value: T) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        print(String(decoding: try encoder.encode(value), as: UTF8.self))
    }

    private static func run(_ args: [String]) throws {
        if args == ["sample"] || args == ["sample", "--json"] {
            var pulse = Pulse(Trial(id: UUID(), end: 0))
            let labels = pulse.sample(event: "forced")
            if args.count == 2 {
                try json(Dictionary(uniqueKeysWithValues: labels.map { ($0.key.rawValue, $0.value) }))
            } else {
                for meter in Meter.allCases { print(labels[meter]?.text ?? "Unavailable") }
            }
            return
        }
        guard let command = args.first else { throw BarError.usage }
        let profile = try Profile.local()
        let handoff = try Handoff(profile: profile, client: SketchyBar(), now: { SketchyBar.now })
        switch command {
        case "status" where args == ["status"] || args == ["status", "--json"]:
            let items = try handoff.read()
            let controlled = items.contains { profile.owner($0.scripting.script) != nil }
            let state = controlled ? try? TrialStorage(profile, waiting: true).read() : nil
            let status = Status(items, profile: profile, pulse: state, now: SketchyBar.now)
            if args.count == 2 { try json(status) } else { status.show() }
        case "start":
            guard args.count <= 2, let minutes = UInt64(args.count == 2 ? args[1] : "240"),
                  (1...240).contains(minutes) else { throw BarError.usage }
            let trial = Trial(id: UUID(), end: SketchyBar.now + minutes * 60 * 1_000_000_000)
            try enroll(trial, handoff)
            try confirm(trial, handoff).show()
        case "stop" where args.count == 1:
            let storage = try TrialStorage(profile, waiting: true)
            defer { withExtendedLifetime(storage) {} }
            let prior = storage.read()?.trial
            if let prior { storage.disarm(prior) }
            try handoff.restore()
            if let prior { storage.forget(prior) }
            print("Restored and verified the original CPU, RAM, disk, battery and clock callbacks.")
        case "pulse" where args.count == 3:
            guard let id = UUID(uuidString: args[1]), let end = UInt64(args[2]) else { throw BarError.usage }
            let event = ProcessInfo.processInfo.environment["SENDER"] ?? "routine"
            try update(Trial(id: id, end: end), handoff, event: event)
        default: throw BarError.usage
        }
    }

    private static func enroll(_ trial: Trial, _ handoff: Handoff) throws {
        let profile = handoff.profile
        guard Meter.allCases.allSatisfy({ access(profile.original($0), X_OK) == 0 }) else { throw BarError.unsupported }
        var pulse = Pulse(trial)
        let labels = pulse.sample(event: "forced")
        let storage = try TrialStorage(profile, waiting: true)
        defer { withExtendedLifetime(storage) {} }
        // A hidden bar can't drive a when-shown trial's restoration timer.
        guard try Presentation(client: SketchyBar(), profile: profile).read().original,
              try handoff.read().allSatisfy({ profile.matches($0) }) else { throw BarError.mismatch }
        if let old = storage.read() { storage.forget(old.trial) }
        try storage.stage(trial)
        do {
            try storage.write(pulse)
            try handoff.start(trial, labels: labels)
            pulse.armed = true
            do {
                try storage.write(pulse)
            } catch {
                try withdraw(trial, handoff, storage)
                throw BarError.rolledBack
            }
        } catch {
            // Keep the recovery path intact after unconfirmed partial issue.
            if error as? BarError != .recovery { storage.forget(trial) }
            throw error
        }
    }

    // Reading our own first paint back isn't proof the bar can run the new
    // callback. Wait for its first independent round trip before success.
    private static func confirm(_ trial: Trial, _ handoff: Handoff) throws -> Status {
        let deadline = SketchyBar.now + 7_000_000_000
        repeat {
            usleep(250_000)
            guard let storage = try? TrialStorage(handoff.profile, waiting: false) else { continue }
            defer { withExtendedLifetime(storage) {} }
            if let pulse = storage.read(), pulse.trial == trial, pulse.armed, pulse.count > 0,
               trial.live(at: SketchyBar.now),
               let items = try? handoff.read(), items.allSatisfy({ handoff.profile.matches($0, trial: trial) }) {
                return Status(items, profile: handoff.profile, pulse: pulse, now: SketchyBar.now)
            }
        } while SketchyBar.now < deadline
        let storage = try TrialStorage(handoff.profile, waiting: true)
        try withdraw(trial, handoff, storage)
        throw BarError.rolledBack
    }

    private static func withdraw(_ trial: Trial, _ handoff: Handoff, _ storage: TrialStorage) throws {
        storage.disarm(trial)
        do { try handoff.restore(only: trial) } catch { throw BarError.recovery }
        storage.forget(trial)
    }

    private static func update(_ trial: Trial, _ handoff: Handoff, event: String) throws {
        let storage: TrialStorage
        do { storage = try TrialStorage(handoff.profile, waiting: event != "routine") }
        catch BarError.busy { return }
        defer { withExtendedLifetime(storage) {} }
        do {
            guard trial.live(at: SketchyBar.now), var pulse = storage.read(), pulse.armed, pulse.trial == trial else {
                throw BarError.mismatch
            }
            let labels = pulse.sample(event: event)
            try handoff.publish(labels, for: trial)
            pulse.count &+= 1
            try storage.write(pulse)
        } catch {
            try withdraw(trial, handoff, storage)
        }
    }
}
