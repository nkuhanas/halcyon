import BarSession
import Foundation
import NativeBar

extension Checks {
    static func nativeRail() throws {
        let session = UUID(), now: UInt64 = 5_000_000_000
        let display: [UInt32] = [7, 55]
        let banks = [[1, 16], [2, 13]]
        let small = NativeRail.Page(displays: display, firstBank: 55, visible: [2, 1],
                                    selected: 2, occupied: [13], banks: banks)
        try expect(small.valid && small.slots(7) == [2, 13] && small.slots(55) == [1, 16], "profile roles")
        let folded = NativeRail.Page(displays: [55], firstBank: 55, visible: [13],
                                     selected: 13, occupied: [1], banks: banks)
        let decoded = try JSONDecoder().decode(NativeRail.Page.self, from: JSONEncoder().encode(folded))
        try expect(decoded.valid && decoded.slots(55) == [2, 13], "folded profile wire")
        let rail = NativeRail(session: session, revision: 2, sent: now, page: decoded)
        for n in 1...20 {
            let click = NativeRail.Selection(rail, slot: n, sequence: 1, now: now)
            try expect(click.applies(to: rail, after: 0, now: now) == [2, 13].contains(n), "off-profile click")
        }
        for invalid in [[], [[1]], [[2], [2]], [[2], [0]], [[], [2]], [[2], [3], [4]]] {
            try expect(!NativeRail.Page(displays: [55], firstBank: 55, visible: [2], selected: 2,
                                        occupied: [], banks: invalid).valid, "invalid profile")
        }
        try expect(!NativeRail.Page(displays: [55], firstBank: 55, visible: [2], selected: 2,
                                    occupied: [4], banks: banks).valid, "unassigned occupancy")
        let page = NativeRail.Page(displays: display, firstBank: 55, visible: [12, 5],
                                   selected: 5, occupied: [1, 5, 11, 12])
        let start = NativeRail(session: session, revision: 1, sent: now, page: page)
        try expect(start.accepts(after: nil, displays: display, now: now), "dual bank")
        func project(_ id: UInt32, fresh: Bool) -> Bank {
            Bank.page(page.slots(id), selected: page.selected, visible: page.visible, occupied: page.occupied,
                      fresh: fresh)
        }
        var link = RailLink()
        try expect(link.receive(start, displays: display, now: now), "initial page")
        try expect(link.current(now) == start && link.next() == nil, "healthy idle link")
        link.disconnect()
        try expect(link.last == start && link.current(now) == nil, "cache labels, disarm clicks immediately")
        let first = link.next()!
        try expect(link.next() == nil && link.consume(first) && !link.consume(first), "single retry")
        let old = link.next()!
        let replacement = NativeRail(session: UUID(), revision: 1, sent: now + 1, page: page)
        try expect(!link.receive(replacement, displays: display.reversed(), now: now + 1), "stale display cut")
        try expect(link.receive(replacement, displays: display, now: now + 1), "new authenticated page")
        try expect(!link.consume(old) && !link.receive(start, displays: display, now: now + 1), "retired epoch")
        try expect(link.current(now + 4_000_000_001) == nil, "disconnect not required for expiry")
        link.disconnect()
        var retries = [Int]()
        while let attempt = link.next() {
            retries.append(attempt.milliseconds)
            try expect(link.consume(attempt) && retries.count <= 6, "bounded reattach")
        }
        try expect(retries.reduce(0, +) < 2_000 && retries.count == 6, "faster than meter pulse")
        link.disconnect(reset: true)
        let pending = link.next()!
        link.disconnect(reset: true)
        try expect(link.last == nil && !link.consume(pending), "pause and topology reset")
        let left = project(55, fresh: true), right = project(7, fresh: true)
        try expect(left.slots[4].style == .focused && right.slots[1].style == .visible, "display roles")
        try expect(left.slots[0].style == .occupied && right.slots[4].style == .empty, "native occupancy")
        try expect(left.canNavigate && right.canNavigate && project(88, fresh: true) == .unavailable, "unknown display")
        try expect(project(55, fresh: false) == left.stale && !left.stale.canNavigate, "disconnected")
        try expect(Bank.page(Array(1...20), selected: 1, visible: [1], occupied: [], fresh: true) == .unavailable,
                   "never render both banks together")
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
            let rendered = Bank.page(fold.slots(55), selected: n, visible: fold.visible, occupied: fold.occupied, fresh: true)
            try expect(rendered.slots.map(\.number) == expected && rendered.canNavigate &&
                       rendered.slots.filter { $0.style == .focused }.map(\.number) == [n], "native folded selection")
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
