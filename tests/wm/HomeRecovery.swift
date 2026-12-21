import DesktopCore
import Foundation
import OwnerDesktop
import WindowPlanner
import WindowSession

func checkHomeRecovery() throws {
    try checkHalfwayMove()
    try checkInterruptedSplit()
    try checkPartialReopen()
    try checkHiddenReopen()
    try checkEmptyReopen()
    try checkParkedOrigin()
    try checkHomeRetries()
}

private func nextLife(_ old: ManagedWindow, _ delta: UInt64, birth: UInt64? = nil) -> ManagedWindow {
    ManagedWindow(id: WindowID(session: old.id.session, epoch: old.id.epoch, generation: old.id.generation + delta),
                  alias: old.alias, process: old.process, birth: birth ?? old.birth)
}

// A worker stopped after hiding one workspace and before showing the next. Passive reads refuse that desk
// until its own workspace is selected again, which is what the next worker does.
private func checkHalfwayMove() throws {
    let r = try Rig()
    let screen = r.screens[0], hidden = try screen.park(screen.work, avoiding: r.screens)
    let desk = try OwnerDesk(session: r.session, screens: r.screens, visible: [2, 11], selected: 2,
                             adopting: [Resident(r.a, slot: 1, frame: hidden), Resident(r.b, slot: 2, frame: hidden)], focused: nil)
    let port = Simulation()
    port.frames = [r.a: hidden, r.b: hidden]
    let tx = Transactions(desk, port)
    try tx.rejoin()
    for _ in 0..<3 { refuses { _ = try tx.notice(r.b, current: { true }) } }
    check(port.submitted == 0 && !tx.uncertain)
    try tx.apply(.owner(OwnerIntent(.workspace(2))))
    check(port.frames[r.a] == hidden && port.frames[r.b].map { !Screen.parked($0, on: r.screens) } == true)
    check(try tx.notice(r.b, current: { true }))
}

// Opening a constrained second app resized the first to half-width at
// x + 6, then the newcomer vanished. Its sibling must retain the saved
// home even as the owner navigates elsewhere during the new writer's bind.
private func checkInterruptedSplit() throws {
    let r = try Rig()
    let original = r.screens[0].work
    let old = try OwnerDesk(session: r.session, screens: r.screens, visible: [1, 11], selected: 1,
                            adopting: [Resident(r.a, slot: 1, frame: original)], focused: nil)
    let ledger = try NativeLedger(old, frames: [r.a: original], login: 3)
    let first = try OwnerDesk(session: r.session, screens: r.screens, visible: [2, 11], selected: 2,
                              adopting: [], focused: nil)
    let port = Simulation()
    let tx = Transactions(first, port)
    try tx.rejoin(following: ledger, gaps: NativeLedger.Gap.summary([.geometry]))
    let fresh = nextLife(r.a, 30)
    let alias = UInt32(fresh.alias)
    let half = Rect(original.x + 6, original.y, original.width / 2, original.height)
    let shifted = half.offset(x: half.x + 20, y: half.y)
    port.frames[fresh] = half
    refuses { try tx.reconnect(fresh, matched: half, current: { true }) }
    for pair: (UInt32?, UInt32?) in [(nil, alias), (alias, nil), (alias + 1, alias), (alias, alias + 1)] {
        check(ChangedFrame(fresh, frame: half, first: pair.0, second: pair.1,
                           repeated: half, sameElement: true) == nil)
    }
    check(ChangedFrame(fresh, frame: half, first: alias, second: alias,
                       repeated: shifted, sameElement: true) == nil)
    check(ChangedFrame(fresh, frame: half, first: alias, second: alias,
                       repeated: half, sameElement: false) == nil)
    let proof = ChangedFrame(fresh, frame: half, first: alias, second: alias, repeated: half, sameElement: true)!
    let home = tx.pendingHomes[alias]!
    check(home.resident(nextLife(fresh, 1), frame: half, screens: r.screens, confirmed: proof) == nil)
    check(home.resident(nextLife(fresh, 1, birth: 1), frame: half, screens: r.screens, confirmed: proof) == nil)
    check(home.resident(fresh, frame: shifted, screens: r.screens, confirmed: proof) == nil)
    check(home.resident(fresh, frame: half, screens: r.screens, confirmed: proof)?.slot == 1)
    refuses { try tx.reconnect(fresh, matched: half, confirmed: proof, current: { false }) }
    check(tx.desk.members.isEmpty && tx.pendingHomes.count == 1 && port.submitted == 0)
    try tx.reconnect(fresh, matched: half, confirmed: proof, current: { true })
    check(tx.pendingHomes.isEmpty && tx.desk.home(fresh) == Slot.id(1) && tx.desk.selected == 2)
    check(port.submitted == 0 && port.frames[fresh] == half)
    try tx.apply(.owner(OwnerIntent(.workspace(3))))
    check(Screen.parked(port.frames[fresh]!, on: r.screens))
    try tx.apply(.owner(OwnerIntent(.workspace(1))))
    check(port.frames[fresh] == original)
    let restarted = try OwnerDesk(session: r.session, screens: r.screens, visible: [1, 11], selected: 1,
                                  adopting: [Resident(fresh, slot: 1, frame: original)], focused: nil)
    port.frames[fresh] = half
    let rebound = Transactions(restarted, port)
    try rebound.rejoin(following: ledger)
    let inbox = OwnerInbox()
    check(inbox.offer(.workspace(1), at: 0, pointer: nil, focus: FocusStamp(rebound.desk.selection, activation: 0),
                      home: 1, revision: rebound.desk.layout.version.revision))
    check(!rebound.repeatsSelection(inbox.take()!) && port.frames[fresh] == half)
    try rebound.apply(.owner(OwnerIntent(.workspace(1))))
    check(port.frames[fresh] == original)
    print("PASS · interrupted split, double identity proof, passive return to 1, next navigation parks and reveals")
}

// Use the actual coalescing file writer. The two topology changes can
// straddle many successful commands, or even a second partial rejoin.
private func checkPartialReopen() throws {
    let r = try Rig()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("homes")
    let cache = Checkpoints(login: 20, url: file)
    let empty = AdmissionHolds(guardian: 80, birth: 91)
    func saved() throws -> NativeLedger {
        cache.flush(holding: empty)
        guard !cache.failed, let value = NativeLedger.read(file, login: 20) else { throw TrialError.inventory }
        return value
    }
    let port = Simulation()
    let missing = [r.a, r.b, r.c], present = [r.d, r.window(5)]
    let slots = [1, 2, 3, 10, 11]
    let seed = zip(missing + present, slots).map { id, slot in
        Resident(id, slot: slot, frame: r.screens[slot == 11 ? 1 : 0].work)
    }
    let initial = try OwnerDesk(session: r.session, screens: r.screens, visible: [4, 11], selected: 4,
                                adopting: seed, focused: nil)
    for item in seed { port.frames[item.window] = item.frame }
    let before = Transactions(initial, port)
    before.checkpoint = cache.submit
    try before.apply(.acquire)
    let original = try saved()
    check(original.count == 5 && original.pendingCount == 0)
    let held = missing.map { port.frames.removeValue(forKey: $0)! }
    check(held.allSatisfy { Screen.parked($0, on: r.screens) })
    func bind(_ prior: NativeLedger, on screens: [Screen]) throws -> Transactions {
        let page = try prior.page(screens: screens, banks: [Array(1...10), Array(11...20)])
        let joined = port.frames.compactMap { prior.resident($0.key, frame: $0.value, screens: screens) }
        let desktop = try OwnerDesk(session: r.session, screens: screens, visible: page.visible, selected: page.selected,
                                    adopting: joined, focused: nil, rememberedSlots: page.remembered)
        let tx = Transactions(desktop, port)
        tx.checkpoint = cache.submit
        let writes = port.submitted
        let reasons: [NativeLedger.Gap.Reason] = joined.count == 2 ? [.suspended, .readback, .readback] : []
        try tx.rejoin(following: prior, gaps: NativeLedger.Gap.summary(reasons))
        check(port.submitted == writes)
        return tx
    }
    let first = try bind(original, on: [r.screens[0]])
    check(first.desk.members == Set(present) && first.pendingHomes.count == 3 && first.recovery.deferred == 3)
    for _ in 0..<10 {
        for slot in [6, 12, 13, 4] { try first.apply(.owner(OwnerIntent(.workspace(slot)))) }
    }
    let partial = try saved()
    check(partial.count == 2 && partial.pendingCount == 3)
    check(NativeLedger.read(file, login: 21) == nil)
    try NativeLedger.preserve(empty, at: file, login: 20)
    let second = try bind(saved(), on: r.screens)
    check(second.desk.visible == [4, 13] && second.desk.members == Set(present) && second.pendingHomes.count == 3)
    check(!second.mayDiscover(1) && second.mayDiscover(20))
    let id = nextLife(r.a, 20)
    port.frames[id] = held[0]
    let writes = port.submitted
    let revision = second.desk.layout.version
    // This includes the exact alias and birth. Ordinary discovery still
    // cannot place the window on the active page by accident.
    refuses { try second.apply(.arrived(id, 4, Placement(), floating: false)) }
    refuses { try second.reconnect(nextLife(r.a, 20, birth: r.a.birth + 1), matched: held[0], current: { true }) }
    refuses { try second.reconnect(id, matched: held[0], current: { false }) }
    var reads = 0
    port.onRead = { _ in reads += 1 }
    refuses { try second.reconnect(id, matched: held[0], current: { reads < 2 }) }
    check(reads == 2)
    port.onRead = { _ in
        port.frames[id] = port.frames[id] == held[0] ? r.screens[0].work : held[0]
    }
    refuses { try second.reconnect(id, matched: held[0], current: { true }) }
    port.onRead = nil
    port.fault = .late
    refuses { try second.reconnect(id, matched: held[0], current: { true }) }
    port.fault = nil
    let absent = port.frames.removeValue(forKey: r.d)!
    refuses { try second.reconnect(id, matched: held[0], current: { true }) }
    port.frames[r.d] = absent
    check(second.desk.layout.version == revision && second.pendingHomes.count == 3 && !second.uncertain)
    try second.reconnect(id, matched: held[0], current: { true })
    check(port.submitted == writes && second.desk.selected == 4 && second.desk.home(id) == Slot.id(1))
    check(second.recovery.rejoined == 1 && second.pendingHomes.count == 2)
    let receipt = Progress.sample(WriterReceipt(writes: second.writes, frames: second.commits,
                                                recovery: second.recovery, unmatched: second.pendingHomes.count))
    let packet = try Wire.encode(receipt)
    check(try JSONDecoder().decode(Progress.self, from: packet) == receipt)
    let summary = String(decoding: packet, as: UTF8.self)
    check(summary.contains("suspended") && summary.contains("readback") && summary.contains("rejoined"))
    for privateField in ["pid", "birth", "alias", "preferred", "parkedOn", "slot"] {
        check(!summary.contains(privateField))
    }
    check(second.recovery.gaps == NativeLedger.Gap.summary([.readback, .readback, .suspended]))
    let mixed = try saved()
    check(mixed.count == 3 && mixed.pendingCount == 2)
    for n in [1, 2] { port.frames[nextLife(missing[n], 20)] = held[n] }
    let final = try bind(mixed, on: r.screens)
    check(final.pendingHomes.isEmpty && final.desk.members.count == 5)
    for i in missing.indices {
        let current = nextLife(missing[i], 20)
        check(final.desk.home(current) == Slot.id(slots[i]))
        try final.apply(.owner(OwnerIntent(.workspace(slots[i]))))
        check(port.frames[current] == r.screens[0].work)
    }
    check(try saved().count == 5)
    print("PASS · 5 → 2 active + 3 retained → 3 + 2 → 5 across two displays, fold, 40 edits and disk coalescing")
    print("PASS · late reconnect rejects new birth, stale/torn/incomplete reads, supersession and wrong-page admission")
}

private func checkHiddenReopen() throws {
    let r = try Rig()
    let frames = Simulation()
    frames.frames = r.frames
    let tx = Transactions(r.desk, frames)
    try tx.apply(.acquire)
    try tx.apply(.owner(OwnerIntent(.float, target: r.a)))
    let prior = try SuspendedHome(r.a, in: tx.desk)
    let frame = frames.frames.removeValue(forKey: r.a)!
    frames.frames[r.c] = nil
    frames.blocked = true
    refuses { _ = try tx.depart([r.c], suspending: [r.a]) }
    check(tx.pendingHomes.isEmpty && tx.desk.members.contains(r.a))
    frames.blocked = false
    _ = try tx.depart([r.c], suspending: [r.a])
    let held = try NativeLedger(tx.desk, frames: frames.frames, login: 12, pending: tx.pendingHomes)
    check(held.count == 2 && held.pendingCount == 1)
    check(held.resident(r.c, frame: r.frames[r.c]!, screens: r.screens) == nil)
    let fresh = nextLife(r.a, 50)
    check(held.resident(fresh, frame: frame, screens: r.screens)?.floating == true)
    // The original worker must demand its retained handle, even when
    // the logical home and both public identities agree.
    let pending = tx.pendingHomes
    let saved = pending[1]!
    typealias State = HomeRetries.Evidence
    let pid = pid_t(r.a.process)
    check(State.classify(saved, owner: pid, birth: nil, visible: frame) == .unavailable)
    check(State.classify(saved, owner: nil, birth: nil, visible: nil) == .missing)
    check(State.classify(saved, owner: pid, birth: r.a.birth + 1, visible: frame) == .retired)
    check(State.classify(saved, owner: pid + 1, birth: r.a.birth, visible: frame) == .retired)
    check(State.classify(saved, owner: pid, birth: r.a.birth, visible: nil) == .unavailable)
    check(State.classify(saved, owner: pid, birth: r.a.birth, visible: frame) == .visible(frame))
    frames.frames[fresh] = frame
    refuses { try tx.resume(prior, as: fresh, sameHandle: false, matched: frame, current: { true }) }
    check(!tx.mayDiscover(1))
    refuses { try tx.resume(prior, as: fresh, sameHandle: true, matched: frame, current: { false }) }
    try tx.resume(prior, as: fresh, sameHandle: true, matched: frame, current: { true })
    check(tx.pendingHomes.isEmpty && tx.desk.home(fresh) == Slot.id(1))

    let other = Simulation()
    other.frames = frames.frames
    let active = [r.b, r.d].compactMap { held.resident($0, frame: frames.frames[$0]!, screens: r.screens) }
    let visible = try OwnerDesk(session: r.session, screens: r.screens, visible: [1, 11], selected: 1,
                                adopting: active, focused: r.b)
    let restart = Transactions(visible, other)
    try restart.rejoin(following: held)
    try restart.reconnect(fresh, matched: frame, current: { true })
    check(other.submitted == 0 && restart.pendingHomes.isEmpty && restart.desk.selection == r.b)
    check(restart.desk.layout.trees[Slot.id(1)]?.isFloating(fresh.id) == true)
    let visibleAgain = try NativeLedger(restart.desk, frames: other.frames, login: 12)
    refuses { _ = try NativeLedger(restart.desk, frames: other.frames, login: 12,
                                   pending: pending) }
    check(visibleAgain.count == 3)

    try tx.apply(.owner(OwnerIntent(.workspace(3))))
    let parked = frames.frames.removeValue(forKey: fresh)!
    let was = try SuspendedHome(fresh, in: tx.desk)
    _ = try tx.depart([], suspending: [fresh])
    let returned = nextLife(fresh, 1)
    frames.frames[returned] = parked
    let writes = frames.submitted
    try tx.resume(was, as: returned, sameHandle: true, matched: parked, current: { true })
    check(tx.desk.home(returned) == Slot.id(1) && tx.desk.selected == 3 && frames.submitted == writes)
    try tx.apply(.owner(OwnerIntent(.workspace(1))))
    check(frames.frames[returned] == frame)
    print("PASS · hidden float survives restart, same-handle return, closed sibling excluded, no focus or layout replay")
}

// Even a completely blind first pass keeps the entire last known set.
// A false expiry here would be indistinguishable from an empty desktop.
private func checkEmptyReopen() throws {
    let rig = try Rig()
    let active = [1, 11]
    let port = Simulation()
    let seed = (1...OwnerDesk.limit).map { n -> Resident in
        let w = rig.window(UInt64(n))
        let frame = Rect((n % 5) * 200, 42, 200, 200)
        port.frames[w] = frame
        return Resident(w, slot: (n - 1) % 20 + 1, frame: frame)
    }
    let full = try OwnerDesk(session: rig.session, screens: rig.screens, visible: active, selected: 1,
                             adopting: seed, focused: nil)
    let actual = Transactions(full, port)
    try actual.apply(.acquire)
    let ledger = try NativeLedger(actual.desk, frames: port.frames, login: 9)
    let empty = try OwnerDesk(session: rig.session, screens: rig.screens, visible: active, selected: 1,
                              adopting: [], focused: nil)
    let tx = Transactions(empty, port)
    try tx.rejoin(following: ledger)
    check(tx.desk.members.isEmpty && tx.pendingHomes.count == OwnerDesk.limit && !tx.mayDiscover(997))
    let preserved = try NativeLedger(tx.desk, frames: [:], login: 9, pending: tx.pendingHomes)
    check(preserved.count == 0 && preserved.pendingCount == OwnerDesk.limit)
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    try preserved.save(file)
    check(NativeLedger.read(file, login: 9) == preserved)
    let held = tx.pendingHomes[2]!
    tx.forget(held)
    check(tx.mayDiscover(997) && tx.mayDiscover(2) && !tx.mayDiscover(1))
    let new = nextLife(rig.a, 1024)
    let corner = try rig.screens[0].park(port.frames[rig.a]!, avoiding: rig.screens)
    port.frames[new] = corner
    let calls = port.submitted
    refuses { try tx.reconnect(new, matched: rig.screens[0].work, current: { true }) }
    try tx.reconnect(new, matched: corner, current: { true })
    check(port.submitted == calls && tx.desk.home(new) == Slot.id(1))
    let inbox = OwnerInbox()
    check(inbox.offer(.workspace(1), at: 0, pointer: nil, focus: FocusStamp(tx.desk.selection, activation: 0),
                      home: 1, revision: tx.desk.layout.version.revision))
    check(!tx.repeatsSelection(inbox.take()!))
    try tx.apply(.owner(OwnerIntent(.workspace(1))))
    check(port.submitted == calls + 1 && port.frames[new] == rig.screens[0].work)
    check(try NativeLedger(tx.desk, frames: port.frames, login: 9, pending: tx.pendingHomes).pendingCount ==
          OwnerDesk.limit - 2)
    print("PASS · zero matches retain all 96 reservations, explicit retirement frees capacity, first selection reveals")
}

private func checkParkedOrigin() throws {
    var r = try Rig()
    try r.finish(.acquire)
    try r.key(.workspace(14))
    let prior = try NativeLedger(r.desk, frames: r.frames, login: 7)
    let old = r.frames[r.d]!
    let laptop = [r.screens[0]]
    let clamped = Rect(10, 80, 880, 580)
    check(Screen.parked(old, on: r.screens) && !Screen.parked(old, on: laptop))
    check(prior.resident(r.d, frame: clamped, screens: laptop)?.slot == 11)
    check(prior.resident(r.a, frame: clamped, screens: laptop) == nil)
    check(prior.resident(nextLife(r.d, 10, birth: 9), frame: clamped, screens: laptop) == nil)
    print("PASS · lost parking display, current geometry corroboration and recycled process rejection")
}

private func checkHomeRetries() throws {
    let ms: UInt64 = 1_000_000
    let box = Rect(1, 1, 301, 222)
    var retry = HomeRetries()
    var evidence: [UInt32: HomeRetries.Evidence] = [3: .visible(box), 1: .visible(box), 2: .visible(box),
                                                        4: .retired, 5: .unavailable, 6: .missing]
    let start = retry.inspect(evidence, now: 0)
    check(start.probe == nil && start.retired == [4] && start.next == 24 * ms)
    evidence[4] = nil
    check(retry.inspect(evidence, now: 24 * ms).probe == 1)
    check(retry.inspect(evidence, now: 25 * ms).probe == 2)
    check(retry.inspect(evidence, now: 26 * ms).probe == 3)
    check(retry.inspect(evidence, now: 27 * ms).probe == nil)
    check(retry.inspect(evidence, now: 144 * ms).probe == 1)
    evidence[6] = .visible(box)
    let after = retry.inspect(evidence, now: 31_000 * ms)
    check(after.retired.isEmpty && after.checkAbsence == nil)
    // Neither a lone gap nor the mere passage of time counts as proof.
    var missing = HomeRetries()
    _ = missing.inspect([1: .missing], now: 0)
    check(missing.inspect([1: .missing], now: 40_000 * ms).checkAbsence == nil)
    for i in 41..<70 {
        check(missing.inspect([1: .missing, 2: .unavailable], now: UInt64(i) * 1000 * ms).checkAbsence == nil)
    }
    let due = missing.inspect([1: .missing, 2: .unavailable], now: 70_000 * ms)
    check(due.checkAbsence == 1 && due.retired.isEmpty && due.probe == nil)
    print("PASS · stable cuts, one retry per census, fair turns, backoff, hidden and missing evidence distinguished")
}
