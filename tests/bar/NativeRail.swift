import BarSession
import Foundation
import NativeBar

extension Checks {
    /// Pages and clicks stay bare frames, so a bar and WM from either side of an update still agree.
    static func launcherWire(_ rail: NativeRail) throws {
        let coder = JSONEncoder(), reader = JSONDecoder()
        guard case .page(let page) = try reader.decode(RailDelivery.self, from: coder.encode(rail)),
              page.revision == rail.revision else { throw Failure("bare page") }
        let window = LauncherWindow(id: 9, bundle: "com.example.notes", app: "Notes", slot: 3, rank: 0)
        let snapshot = LauncherSnapshot(mode: .windows, revision: 4, windows: [window], floating: true)
        guard case .launcher(let read) = try reader.decode(RailDelivery.self, from: coder.encode(["launcher": snapshot])),
              read.windows == [window], read.mode == .windows, read.floating == true else { throw Failure("launcher snapshot") }
        // A WM without the field still opens the launcher: the action then says Toggle.
        guard case .launcher(let older) = try reader.decode(RailDelivery.self, from: Data(#"{"launcher":{"mode":"search","revision":1,"windows":[]}}"#.utf8)),
              older.floating == nil else { throw Failure("launcher snapshot without floating") }
        let titles = LauncherTitles(revision: 4, items: [.init(id: 9, title: "Fixture")])
        guard case .titles(let named) = try reader.decode(RailDelivery.self, from: coder.encode(["titles": titles])),
              named.items.first?.title == "Fixture" else { throw Failure("launcher titles") }
        let click = NativeRail.Selection(rail, slot: 2, sequence: 1, now: rail.sent)
        guard case .selection = try reader.decode(RailRequest.self, from: coder.encode(click)) else { throw Failure("bare click") }
        for request in [LauncherRequest.window(revision: 4, id: 9), .launch(revision: 4, bundle: "com.example.notes"),
                        .action(revision: 4, route: "window.solo"), .terminal(revision: 4, directory: "/"),
                        .titles(revision: 4, ids: [9])] {
            guard case .launcher(let read) = try reader.decode(RailRequest.self, from: coder.encode(["launcher": request])),
                  read == request else { throw Failure("launcher request") }
        }
        for malformed in [#"{"launcher":{"open":{}}}"#, #"{"launcher":7}"#, #"{}"#] {
            try expect((try? reader.decode(RailRequest.self, from: Data(malformed.utf8))) == nil, "malformed request")
        }
    }

    static func nativeRail() throws {
        let session = UUID(), now: UInt64 = 5_000_000_000
        let display: [UInt32] = [7, 55]
        let banks = [[1, 16], [2, 13]]
        let small = NativeRail.Page(displays: display, visible: [2, 1],
                                    selected: 2, occupied: [13], banks: banks)
        try expect(small.valid && small.slots(7) == [2, 13] && small.slots(55) == [1, 16], "profile roles")
        let folded = NativeRail.Page(displays: [55], visible: [13],
                                     selected: 13, occupied: [1], banks: banks)
        let decoded = try JSONDecoder().decode(NativeRail.Page.self, from: JSONEncoder().encode(folded))
        try expect(decoded.valid && decoded.slots(55) == [2, 13], "folded profile wire")
        let rail = NativeRail(session: session, revision: 2, sent: now, page: decoded)
        try launcherWire(rail)
        for n in 1...20 {
            let click = NativeRail.Selection(rail, slot: n, sequence: 1, now: now)
            try expect(click.applies(to: rail, after: 0, now: now) == [2, 13].contains(n), "off-profile click")
        }
        for invalid in [[], [[1]], [[2], [2]], [[2], [0]], [[], [2]], [[2], [3], [4], [5]]] {
            try expect(!NativeRail.Page(displays: [55], visible: [2], selected: 2,
                                        occupied: [], banks: invalid).valid, "invalid profile")
        }
        try expect(!NativeRail.Page(displays: [55], visible: [2], selected: 2,
                                    occupied: [4], banks: banks).valid, "unassigned occupancy")
        let owner = [Array(1...10), Array(11...20)]
        let page = NativeRail.Page(displays: display, visible: [12, 5],
                                   selected: 5, occupied: [1, 5, 11, 12], banks: owner)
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
        try expect(Bank.page(Array(1...20), selected: 1, visible: [1, 12], occupied: [], fresh: true) == .unavailable,
                   "two shown workspaces on one display")
        try expect(page.slots(7) == Array(11...20) && page.slots(55) == Array(1...10), "external main")
        try expect(!start.accepts(after: nil, displays: [55, 7], now: now), "renumbered")
        try expect(!start.accepts(after: nil, displays: display, now: now - 1), "future")
        try expect(!start.accepts(after: nil, displays: display, now: now + 4_000_000_000), "expired")
        for bad in [[5, 6], [5, 5], [12], [12, 0]] {
            try expect(!NativeRail.Page(displays: display, visible: bad,
                                       selected: 5, occupied: [], banks: owner).valid, "conflicting banks")
        }
        // Three banks: each display draws the bank of the workspace it shows.
        let split = [Array(1...10), Array(11...15), Array(16...20)]
        let three = NativeRail.Page(displays: [7, 55, 9], visible: [3, 12, 18], selected: 18, occupied: [], banks: split)
        try expect(three.valid && three.slots(7) == split[0] && three.slots(55) == split[1] && three.slots(9) == split[2],
                   "three banks")
        let shared = NativeRail.Page(displays: display, visible: [3, 18], selected: 3, occupied: [12], banks: split)
        try expect(shared.valid && shared.slots(7) == split[0] && shared.slots(55) == split[1] + split[2],
                   "two external banks on one display")
        let sharedView = NativeRail(session: session, revision: 1, sent: now, page: shared)
        for slot in 1...20 {
            let event = NativeRail.Selection(sharedView, slot: slot, sequence: 1, now: now)
            try expect(event.applies(to: sharedView, after: 0, now: now), "folded bank click")
        }
        for (screens, shown) in [([7, 55, 9, 4], [3, 12, 18, 1]), ([7, 55, 9], [3, 12, 14]), ([7, 55], [3, 21])] as [([UInt32], [Int])] {
            try expect(!NativeRail.Page(displays: screens, visible: shown, selected: 3, occupied: [], banks: split).valid,
                       "invalid three-bank page")
        }
        // One display: 1-10 or 11-20, whether the profile has two banks or three.
        for (banks, n) in [owner, split].flatMap({ banks in (1...20).map { (banks, $0) } }) {
            let fold = NativeRail.Page(displays: [55], visible: [n],
                                       selected: n, occupied: [1, 10, 11, 20], banks: banks)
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
        print("PASS · native workspace stream, 120 heartbeats, two and three banks, expiry, stale release and peer denial")
    }
}
