import BarSession
import Foundation

extension Checks {
    static func nativeRail() throws {
        let session = UUID(), now: UInt64 = 5_000_000_000
        let display: [UInt32] = [7, 55]
        let page = NativeRail.Page(displays: display, firstBank: 55, visible: [12, 5],
                                   selected: 5, occupied: [1, 5, 11, 12])
        let start = NativeRail(session: session, revision: 1, sent: now, page: page)
        try expect(start.accepts(after: nil, displays: display, now: now), "dual bank")
        try expect(page.slots(7) == Array(11...20) && page.slots(55) == Array(1...10), "external main")
        try expect(!start.accepts(after: nil, displays: [55, 7], now: now), "renumbered")
        try expect(!start.accepts(after: nil, displays: display, now: now - 1), "future")
        try expect(!start.accepts(after: nil, displays: display, now: now + 4_000_000_000), "expired")
        for bad in [[5, 12], [5, 5], [12], [12, 0]] {
            try expect(!NativeRail.Page(displays: display, firstBank: 55, visible: bad,
                                       selected: 5, occupied: []).valid, "conflicting banks")
        }
        for n in 1...20 {
            let fold = NativeRail.Page(displays: [55], firstBank: 55, visible: [n],
                                       selected: n, occupied: [1, 10, 11, 20])
            let expected = n <= 10 ? Array(1...10) : Array(11...20)
            try expect(fold.valid && fold.slots(55) == expected && fold.slots(7).isEmpty, "folded bank")
            let view = NativeRail(session: session, revision: UInt64(n), sent: now, page: fold)
            for slot in 1...20 {
                let event = NativeRail.Selection(view, slot: slot, sequence: 1, now: now)
                try expect(event.applies(to: view, after: 0, now: now) == expected.contains(slot),
                           "folded bank release")
            }
        }
        let press = NativeRail.Selection(start, slot: 12, sequence: 1, now: now)
        try expect(press.applies(to: start, after: 0, now: now), "in-scope release")
        try expect(!press.applies(to: start, after: 1, now: now), "duplicate")
        try expect(!press.applies(to: start, after: 0, now: now + 200_000_000), "late release")
        for bad in [0, -1, 21] {
            let event = NativeRail.Selection(start, slot: bad, sequence: 1, now: now)
            try expect(!event.applies(to: start, after: 0, now: now), "invalid destination")
        }
        let changed = NativeRail(session: session, revision: 2, sent: now, page: page)
        let reconnect = NativeRail(session: UUID(), revision: 1, sent: now, page: page)
        try expect(!press.applies(to: changed, after: 0, now: now), "changed ledger")
        try expect(!press.applies(to: reconnect, after: 0, now: now), "new writer")
        try expect(!start.accepts(after: changed, displays: display, now: now), "out of order")
        try expect(!reconnect.accepts(after: start, displays: display, now: now), "wrong session")
        let (a, b) = try Channel.pair()
        defer { close(a); close(b) }
        try RailEndpoint.configure(a)
        try refusal { try RailEndpoint.authenticate(a, expecting: .bar) }
        try refusal { try RailEndpoint.authenticate(a, expecting: .writer) }
        try refusal { try RailEndpoint.address(String(repeating: "x", count: 128)) { _, _ in 0 } }
        // The old overlay lost its anchor after 21 seconds. Crossing that
        // boundary must not depend on any AeroSpace report or AX element.
        var prior = start
        for i in 1...120 {
            let stamp = now + UInt64(i) * 1_000_000_000
            let beat = NativeRail(session: session, revision: 1, sent: stamp, page: page)
            let next = try JSONDecoder().decode(NativeRail.self, from: JSONEncoder().encode(beat))
            try expect(next.accepts(after: prior, displays: display, now: stamp), "heartbeat")
            prior = next
        }
        print("PASS · native workspace stream, 120 heartbeats, both banks, expiry, stale release and peer denial")
    }
}
