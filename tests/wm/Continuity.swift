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
    let page = try cache.page(displays: 2, banks: banks)
    refuses { _ = try cache.page(displays: 1, banks: [[1, 2], [3, 4]]) }
    check(try cache.page(displays: 1, banks: banks).visible == [2] && page.visible == [2, 11] && page.selected == 2)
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
