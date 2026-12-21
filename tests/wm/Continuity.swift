import Darwin
import DesktopCore
import Foundation
import OwnerDesktop
import WindowPlanner
import WindowSession

func checkContinuity() throws {
    let ms: UInt64 = 1_000_000
    var policy = ResidentLifecycle()
    for _ in 0..<100 {
        let delay = policy.next(.topology, wasActive: false)!
        check((250 * ms...8_000 * ms).contains(delay))
    }
    check(policy.next(.lost, wasActive: true) == 250 * ms)
    check(policy.next(.writerCrash, wasActive: true) == nil)
    // A held button never lengthens the wait, and an interrupted move is finished once, not in a loop.
    check(policy.next(.topology, wasActive: true) == 250 * ms)
    for issue: TrialError in [.heldInput, .secureEntry, .heldInput] { check(policy.next(issue, wasActive: false) == 50 * ms) }
    check(policy.next(.topology, wasActive: false) == 500 * ms)
    check(!policy.unfinished)
    policy.left(halfway: false, at: 1_000 * ms)
    check(!policy.unfinished)
    policy.left(halfway: true, at: 2_000 * ms)
    check(policy.unfinished)
    policy.left(halfway: true, at: 31_000 * ms)
    check(!policy.unfinished)
    policy.left(halfway: true, at: 32_000 * ms)
    check(policy.unfinished)
    var held = Refusals()
    for issue: TrialError in [.readback, .focusChanged, .changedFrame, .unsettledWindow, .noTarget, .sizeMismatch] {
        check(held.contain(issue, uncertain: false))
        check(!held.contain(issue, uncertain: true))
    }
    for issue: TrialError in [.writerCrash, .lost, .topology, .lease, .reusedWindow, .cancelled] {
        check(!held.contain(issue, uncertain: false))
    }
    check(held.count == 6)
    let fixture = try Rig()
    let a = fixture.a, b = fixture.b
    let port = Simulation()
    port.frames = fixture.frames
    let tx = Transactions(fixture.desk, port)
    try tx.apply(.acquire)
    let before = port.submitted
    var closes = CloseWatch()
    closes.sent(a, in: 1, reply: false, now: 0)
    check(closes.contains(a) && closes.affects(1) && !closes.affects(11))
    closes.sent(a, in: 1, reply: false, now: ms)
    closes.sent(b, in: 1, reply: true, now: ms)
    closes.departed(fixture.c, hidden: false)
    check(closes.counts.pending == 2 && closes.counts.sent == 2)
    check(closes.next(after: 679 * ms) == 680 * ms)
    closes.departed(b, hidden: true)
    check(closes.next(after: 680 * ms) == nil && !closes.affects(1))
    check(closes.counts.unresolved == 1 && closes.counts.noReply == 1 && closes.counts.hidden == 1)
    check(tx.desk.members.contains(a) && port.submitted == before)
    try tx.apply(.owner(OwnerIntent(.workspace(10))))
    check(tx.desk.selected == 10 && !tx.uncertain)
    var absence = Departures()
    port.frames[a] = nil
    check(try absence.inspect([a: .absent], now: 1_550 * ms) == .wait(until: 1_560 * ms))
    check(try absence.inspect([a: .absent], now: 1_560 * ms) == .retire([a], since: 1_550 * ms))
    try tx.apply(.gone(a))
    closes.departed(a, hidden: false)
    check(closes.counts.removed == 0 && closes.counts.unresolved == 1)
    try tx.apply(.owner(OwnerIntent(.workspace(1))))
    check(tx.desk.selection == b && !tx.desk.members.contains(a))
    closes.sent(b, in: 1, reply: false, now: 2_000 * ms)
    closes.departed(b, hidden: false)
    check(closes.counts.pending == 0 && closes.counts.removed == 1)
    print("PASS · no close reply, separate holds, 680 ms expiry, navigation, 1.56 s late removal, no duplicate")
    try checkCheckpoint()
    try checkDisplayMemory()
    try checkRegroupedBanks()
}

private func checkCheckpoint() throws {
    let r = try Rig()
    let port = Simulation()
    port.frames = r.frames
    let tx = Transactions(r.desk, port)
    try tx.apply(.acquire)
    try tx.apply(.owner(OwnerIntent(.float, target: r.a)))
    try tx.apply(.owner(OwnerIntent(.workspace(2))))
    let login: UInt32 = 42
    let cache = try NativeLedger(tx.desk, frames: port.frames, login: login)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("homes")
    try cache.save(url)
    check(NativeLedger.read(url, login: login) == cache && NativeLedger.read(url, login: 7) == nil)
    let link = root.appendingPathComponent("decoy")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
    check(NativeLedger.read(link, login: login) == nil)
    check(chmod(url.path, 0o644) == 0 && NativeLedger.read(url, login: login) == nil)
    try Data("{}".utf8).write(to: url)
    check(NativeLedger.read(url, login: login) == nil)
    try cache.save(url)
    let banks = [Array(1...10), Array(11...20)]
    let page = try cache.page(screens: r.screens, banks: banks)
    refuses { _ = try cache.page(screens: [r.screens[0]], banks: [[1, 2], [3, 4]]) }
    check(try cache.page(screens: [r.screens[0]], banks: banks).visible == [2] && page.visible == [2, 11] && page.selected == 2)
    let reused = ManagedWindow(id: r.a.id, alias: r.a.alias, process: r.a.process, birth: r.a.birth + 1)
    check(cache.resident(reused, frame: port.frames[r.a]!, screens: r.screens) == nil)
    var homes: [Resident] = []
    for (id, frame) in port.frames {
        let next = ManagedWindow(id: WindowID(session: r.session, epoch: 1, generation: id.id.generation + 10),
                                 alias: id.alias, process: id.process, birth: id.birth)
        let saved = cache.resident(next, frame: frame, screens: r.screens)!
        check(saved.floating == (id == r.a) && Slot.id(saved.slot) == tx.desk.home(id))
        homes.append(saved)
    }
    let desk = try OwnerDesk(session: r.session, screens: r.screens, visible: page.visible, selected: page.selected,
                             adopting: homes, focused: nil)
    let peer = Simulation()
    let fresh = Transactions(desk, peer)
    refuses { try fresh.rejoin() }
    for (id, frame) in port.frames {
        peer.frames[homes.first { $0.window.alias == id.alias }!.window] = frame
    }
    peer.fault = .late
    refuses { try fresh.rejoin() }
    peer.fault = nil
    try fresh.rejoin()
    check(peer.submitted == 0 && fresh.commits == 1 && fresh.desk.selected == 2)
    refuses { try fresh.rejoin() }
    try fresh.apply(.owner(OwnerIntent(.workspace(1))))
    check(fresh.desk.selected == 1 && peer.submitted > 0)
    print("PASS · native reopen, login/reuse/partial/stale fences, zero replayed frames and fresh work")
}

private func checkDisplayMemory() throws {
    var rig = try Rig()
    let banks = [Array(1...10), Array(11...20)]
    try rig.finish(.acquire)
    try rig.key(.workspace(2))
    try rig.key(.workspace(14))
    let saved = try NativeLedger(rig.desk, frames: rig.frames, login: 7)
    let original = try saved.page(screens: rig.screens, banks: banks)
    check(original.selected == 14 && original.visible == [2, 14])
    refuses { _ = try saved.page(screens: [], banks: banks) }
    let laptop = [rig.screens[0]]
    let survivor = try saved.page(screens: laptop, banks: banks)
    check(survivor.visible == [2] && survivor.selected == 2 && survivor.remembered == [2, 14])
    let lidClosed = try saved.page(screens: [rig.screens[1]], banks: banks)
    check(lidClosed.visible == [14] && lidClosed.selected == 14)

    // Reconstruct on one screen, pick a different page, then return with
    // the former external number reused for the laptop. No alias grants.
    var homes: [Resident] = []
    for (id, frame) in rig.frames {
        guard let entry = saved.resident(id, frame: frame, screens: laptop) else { fatalError("lost home") }
        homes.append(entry)
    }
    let desk = try OwnerDesk(session: rig.session, screens: laptop, visible: survivor.visible,
                             selected: survivor.selected, adopting: homes, focused: nil,
                             banks: banks, rememberedSlots: survivor.remembered)
    let port = Simulation()
    port.frames = rig.frames
    let tx = Transactions(desk, port)
    try tx.rejoin()
    check(port.submitted == 0 && tx.desk.members == rig.desk.members)
    try tx.apply(.owner(OwnerIntent(.workspace(9))))
    let folded = try NativeLedger(tx.desk, frames: port.frames, login: 7)
    let session = SessionID("reattached")
    let revised = try rig.screens.enumerated().map { index, old in
        try Screen(id: DisplayID(session: session, epoch: 1, generation: UInt64(index + 10)),
                   number: index == 0 ? 5 : 4, builtIn: old.panel.builtIn, main: old.panel.main,
                   scale: old.panel.scale, bounds: old.bounds, work: old.work)
    }
    let restored = try folded.page(screens: revised, banks: banks)
    check(restored.visible == [9, 14] && restored.selected == 9)
    try tx.apply(.owner(OwnerIntent(.workspace(12))))
    let other = try NativeLedger(tx.desk, frames: port.frames, login: 7)
    let both = try other.page(screens: revised, banks: banks)
    check(both.visible == [9, 12] && both.selected == 12)
    refuses {
        _ = try OwnerDesk(session: session, screens: revised, visible: both.visible,
                          selected: both.selected, adopting: homes, focused: nil)
    }
    let matched = port.frames.compactMap { id, frame in
        let fresh = ManagedWindow(id: WindowID(session: session, epoch: 1, generation: id.id.generation + 20),
                                  alias: id.alias, process: id.process, birth: id.birth)
        return other.resident(fresh, frame: frame, screens: revised)
    }
    let full = try OwnerDesk(session: session, screens: revised, visible: both.visible,
                             selected: both.selected, adopting: matched, focused: nil,
                             banks: banks, rememberedSlots: both.remembered)
    check(full.members.count == rig.desk.members.count && full.selected == 12)
    for id in full.members {
        guard let old = rig.desk.members.first(where: { id.alias == $0.alias }) else { fatalError("unexpected identity") }
        check(full.home(id) == rig.desk.home(old) && !full.members.contains(old))
    }
    refuses {
        _ = try OwnerDesk(session: rig.session, screens: laptop, visible: [2], selected: 2,
                          adopting: [], focused: nil, banks: banks, rememberedSlots: [1, 14])
    }
    print("PASS · preserve surviving bank, closed lid, folded switches, reconnect with reused display numbers and all homes")
}

// A profile that splits the external bank keeps every slot in order, so
// parked homes stay valid. A third display then takes the second half.
private func checkRegroupedBanks() throws {
    var rig = try Rig()
    try rig.finish(.acquire)
    try rig.key(.workspace(2))
    try rig.key(.workspace(17))
    let saved = try NativeLedger(rig.desk, frames: rig.frames, login: 7)
    let split = [Array(1...10), Array(11...15), Array(16...20)]
    refuses { _ = try saved.page(screens: rig.screens, banks: [Array(1...10), Array(11...14) + [16, 15] + Array(17...20)]) }
    refuses { _ = try saved.page(screens: rig.screens, banks: [Array(1...10), Array(11...19)]) }
    let two = try saved.page(screens: rig.screens, banks: split)
    check(two.visible == [2, 17] && two.selected == 17 && two.remembered == [2, 11, 17])
    let homes = rig.frames.compactMap { id, frame in saved.resident(id, frame: frame, screens: rig.screens) }
    let desk = try OwnerDesk(session: rig.session, screens: rig.screens, visible: two.visible, selected: two.selected,
                             adopting: homes, focused: nil, banks: split, rememberedSlots: two.remembered)
    check(desk.members == rig.desk.members && desk.visible == [2, 17]
          && desk.layout.panel(for: Slot.id(11))?.id == rig.screens[1].panel.id)
    for id in desk.members { check(desk.home(id) == rig.desk.home(id)) }

    let regrouped = try NativeLedger(desk, frames: rig.frames, login: 7)
    let laptop = try regrouped.page(screens: [rig.screens[0]], banks: split)
    check(laptop.visible == [2] && laptop.selected == 2 && laptop.remembered == [2, 11, 17])
    let lidClosed = try regrouped.page(screens: [rig.screens[1]], banks: split)
    check(lidClosed.visible == [17] && lidClosed.selected == 17)
    // The new display sits right of the laptop. The existing external stays left.
    let third = try Screen(id: DisplayID(session: rig.session, epoch: 1, generation: 3), number: 6,
                           builtIn: false, main: false, scale: 1,
                           bounds: Rect(1501, 0, 1920, 1080), work: Rect(1501, 34, 1920, 1046))
    let screens = rig.screens + [third]
    let three = try regrouped.page(screens: screens, banks: split)
    check(three.visible == [2, 11, 17] && three.selected == 17)
    let wide = try OwnerDesk(session: rig.session, screens: screens, visible: three.visible, selected: three.selected,
                             adopting: rig.frames.compactMap { regrouped.resident($0, frame: $1, screens: screens) },
                             focused: nil, banks: split, rememberedSlots: three.remembered)
    check(wide.members.count == rig.desk.members.count && wide.visible == [2, 11, 17]
          && wide.layout.panel(for: Slot.id(11))?.id == rig.screens[1].panel.id
          && wide.layout.panel(for: Slot.id(17))?.id == third.panel.id)
    refuses { _ = try regrouped.page(screens: screens + [third], banks: split) }
    refuses {
        _ = try OwnerDesk(session: rig.session, screens: screens, visible: [2, 11], selected: 2,
                          adopting: [], focused: nil, banks: [Array(1...10), Array(11...20)])
    }
    print("PASS · regrouped banks keep every home, fold onto two displays and spread over three")
}
