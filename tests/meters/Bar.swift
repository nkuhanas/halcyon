import BarTrial
import Foundation
import SystemMeters

// A private in-memory peer. Assert the exact field allowlist independently
// of the production encoder. Never invoke a plugin, vendor, or hardware read.
private final class TestBar: BarExchange {
    let profile: Profile
    var items: [Meter: [String: String]] = [:]
    var writes: [String] = []
    var failureAfter: Int?
    var ignoreOnce: String?
    var missing: Meter?
    var tamperOnce = false
    var now: UInt64 = 1
    var afterRead: UInt64?

    init(_ profile: Profile) {
        self.profile = profile
        for (name, seconds, mask) in [(Meter.cpu, 2, 0), (.memory, 2, 0), (.disk, 5, 0),
                                      (.battery, 30, 16_392), (.clock, 30, 8)] {
            items[name] = [
                "script": "/Users/test/.config/sketchybar/plugins/\(name.rawValue).sh",
                "click_script": "(null)", "updates": "when_shown", "update_freq": String(seconds),
                "mask": String(mask), "label": "before", "label.color": "0xff123456"]
        }
    }

    func perform(_ request: BarRequest) throws -> Data {
        var args = request.arguments[...]
        var result = Data()
        while let verb = args.popFirst() {
            guard let target = args.popFirst(), let name = Meter(rawValue: target),
                  name != missing, let entry = items[name] else { throw BarError.invalid }
            if verb == "--query" {
                let row: [String: Any] = [
                    "name": target, "type": "item", "unexpected": ["}\"]", "escaped \\\" {"],
                    "geometry": ["drawing": entry["drawing"] ?? "on"],
                    "scripting": [
                        "script": entry["script"]!, "click_script": entry["click_script"]!,
                        "updates": entry["updates"]!, "update_freq": Int(entry["update_freq"]!)!,
                        "update_mask": Int(entry["mask"]!)!
                    ] as [String: Any],
                    "label": ["value": entry["label"]!, "color": entry["label.color"]!]
                ]
                result.append(try JSONSerialization.data(withJSONObject: row))
                result.append(10)
            } else {
                try check(verb == "--set" && result.isEmpty, "unauthorized verb or interleaved read")
                while let next = args.first, !next.hasPrefix("--") {
                    args = args.dropFirst()
                    let pair = next.split(separator: "=", maxSplits: 1).map(String.init)
                    try check(pair.count == 2 && ["script", "label", "label.color", "update_freq"].contains(pair[0]),
                              "unauthorized property")
                    writes.append(target + "." + pair[0])
                    if ignoreOnce == target + "." + pair[0] { ignoreOnce = nil }
                    else { items[name]?[pair[0]] = pair[1] }
                    if let count = failureAfter, writes.count == count {
                        failureAfter = nil
                        throw BarError.timeout
                    }
                }
            }
        }
        if let afterRead { now = afterRead; self.afterRead = nil }
        if tamperOnce && !writes.isEmpty { tamperOnce = false; result.removeLast(2) }
        return result
    }

    var handoff: Handoff { Handoff(profile: profile, client: self, now: { self.now }) }
}

private func mustFail(_ expected: BarError, context: String = #function, _ operation: () throws -> Void) throws {
    do { try operation() }
    catch let error as BarError {
        try check(error == expected, "\(context) · got \(error), expected \(expected)")
        return
    }
    throw Failure(description: "unexpected success, expected \(expected)")
}

extension MeterChecks {
    static func bar() throws {
        let profile = try Profile(home: "/Users/test", directory: "/private/tmp/test")
        for path in ["/tmp/..", "/tmp/sp ace", "relative", "/tmp/foo\n", "/tmp/$(whoami)", "/tmp/;"] {
            try mustFail(.storage) { _ = try Profile(home: "/Users/test", directory: path) }
        }
        let lease = Trial(id: UUID(), end: 100)
        let later = Trial(id: UUID(), end: 200)
        let script = profile.callback(lease)
        try check(profile.owner(script) == lease && profile.owner(script + ";") == nil, "nonexact callback")
        let labels: [Meter: Label] = [
            .cpu: .cpu(30), .memory: .memory(MemoryUse(freePercent: 80, physicalBytes: 16 << 30)),
            .disk: .disk(StartupDisk(capacity: 100, available: 58, blockSize: 1_000_000_000)),
            .battery: .battery(Battery(current: 80, maximum: 100, supply: .adapter, charging: false, watts: 60)),
            .clock: .clock(Date(timeIntervalSince1970: 0), zone: .gmt)]
        let peer = TestBar(profile)
        let bar = peer.handoff
        let original = try bar.read().map(\.scripting)
        try mustFail(.unready) { try bar.start(lease, labels: [.cpu: .cpu(nil)]) }
        try check(peer.writes.isEmpty, "wrote without complete data")
        let claimed = try bar.start(lease, labels: labels)
        try check(claimed.map { $0.scripting.update_freq } == [2, 0, 0, 0, 0], "multiple scheduled processes")
        try check(claimed.allSatisfy { $0.scripting.script == script }, "mismatched callbacks")
        try check(claimed.map { $0.scripting.update_mask } == [0, 0, 0, 16_392, 8], "lost wake or power event")
        try mustFail(.mismatch) { try bar.start(later, labels: labels) }
        peer.writes = []
        try bar.publish(labels, for: lease)
        try check(peer.writes.isEmpty, "redrew unchanged labels")
        try bar.publish([.cpu: .cpu(90)], for: lease)
        try check(peer.writes == ["cpu.label", "cpu.label.color"], "wrote outside delta")
        peer.writes = []
        peer.afterRead = 100
        try mustFail(.timeout) { try bar.publish([.cpu: .cpu(12)], for: lease) }
        try check(peer.writes.isEmpty, "published at equality")
        try bar.restore(only: lease)
        try check(try bar.read().map(\.scripting) == original, "inexact rollback")
        try bar.start(later, labels: labels)
        peer.writes = []
        try mustFail(.mismatch) { try bar.publish([.cpu: .cpu(0)], for: lease) }
        try mustFail(.mismatch) { try bar.restore(only: lease) }
        try check(peer.writes.isEmpty, "stale pulse touched a new session")
        try bar.restore()
        peer.writes = []
        try bar.restore()
        try check(peer.writes.isEmpty, "non-idempotent rollback")

        // An interrupted change at any of the 20 positions must release every
        // changed callback, even when only one property of one item made it.
        for failure in 1...20 {
            let fake = TestBar(profile)
            fake.failureAfter = failure
            try mustFail(.rolledBack, context: "failure after \(failure)") { try fake.handoff.start(lease, labels: labels) }
            try check(try fake.handoff.read().map(\.scripting) == original, "partial write \(failure)")
        }
        for ignored in ["disk.script", "memory.update_freq", "battery.label", "clock.label.color", "torn"] {
            let fake = TestBar(profile)
            fake.ignoreOnce = ignored
            fake.tamperOnce = ignored == "torn"
            try mustFail(.rolledBack, context: ignored) { try fake.handoff.start(lease, labels: labels) }
            try check(try fake.handoff.read().map(\.scripting) == original, "unverified takeover \(ignored)")
        }

        // Simulate interruption after any rate or script restoration.
        // No legacy plugin can be left paired with a disabled trial timer.
        for failure in 1...9 {
            let fake = TestBar(profile)
            try fake.handoff.start(lease, labels: labels)
            fake.writes = []
            fake.failureAfter = failure
            try mustFail(.timeout) { try fake.handoff.restore(only: lease) }
            let interrupted = try fake.handoff.read()
            try check(interrupted.allSatisfy {
                profile.owner($0.scripting.script) == lease || profile.matches($0)
            }, "stranded legacy timer at \(failure)")
            try fake.handoff.restore(only: lease)
            try check(try fake.handoff.read().map(\.scripting) == original, "restore retry \(failure)")
        }
        for dropped in ["clock.update_freq", "battery.script"] {
            let fake = TestBar(profile)
            try fake.handoff.start(lease, labels: labels)
            fake.ignoreOnce = dropped
            try mustFail(dropped == "clock.update_freq" ? .recovery : .mismatch) {
                try fake.handoff.restore(only: lease)
            }
            try fake.handoff.restore(only: lease)
            try check(try fake.handoff.read().map(\.scripting) == original, "ignored restore field")
        }
        let external = TestBar(profile)
        external.items[.cpu]?["drawing"] = "off"
        try mustFail(.mismatch) { try external.handoff.start(lease, labels: labels) }
        external.items[.cpu]?["drawing"] = "on"
        external.items[.battery]?["click_script"] = "existing interaction"
        try mustFail(.mismatch) { try external.handoff.start(lease, labels: labels) }
        try check(external.writes.isEmpty, "unexpected owner control changed")
        external.items[.battery]?["click_script"] = "(null)"
        try external.handoff.start(lease, labels: labels)
        external.items[.memory]?["script"] = "new user choice"
        external.items[.clock]?["update_freq"] = "120"
        external.writes = []
        try mustFail(.mismatch) { try external.handoff.publish([.cpu: .cpu(1)], for: lease) }
        try check(external.writes.isEmpty, "issued across a manual change")
        try mustFail(.mismatch) { try external.handoff.restore(only: lease) }
        try check(external.items[.memory]?["script"] == "new user choice"
                  && external.items[.clock]?["update_freq"] == "120", "clobbered manual changes")
        let removed = TestBar(profile)
        try removed.handoff.start(lease, labels: labels)
        removed.missing = .memory
        try mustFail(.recovery) { try removed.handoff.restore(only: lease) }
        for name in Meter.allCases where name != .memory {
            try check(removed.items[name]?["script"] == profile.original(name), "surviving script stranded")
        }
        print("PASS · five-only writes, 20 interrupted handoffs, 9 interrupted rollbacks, expiry, stale pulse, missing peer and manual override")
    }
}
