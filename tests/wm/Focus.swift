import DesktopCore
import Foundation
import OwnerDesktop
import WindowPlanner
import WindowSession

func checkFocusDecoration() throws {
    let ms: UInt64 = 1_000_000
    var r = try Rig()
    let (a, b, c, d) = (r.a, r.b, r.c, r.d)
    try r.finish(.acquire)
    func target(_ w: ManagedWindow, _ frame: Rect? = nil, pid: pid_t = 1024,
                alias: UInt32? = nil) -> FocusTarget? {
        FocusTarget(desk: r.desk, focused: w, alias: alias ?? UInt32(w.alias),
                    process: pid, bounds: frame ?? r.frames[w]!)
    }
    guard let first = target(a), let frame = r.frames[a] else { throw FailureAtFocus() }
    check(first.frame == CGRect(x: 0, y: 0, width: 700, height: 1006))
    check(target(b) == nil && target(c) == nil && target(d) == nil)
    check(target(a, pid: 1025) == nil && target(a, alias: 2) == nil)
    let recycled = ManagedWindow(id: a.id, alias: a.alias, process: a.process, birth: a.birth + 1)
    check(target(recycled, frame) == nil)
    check(target(a, r.frames[c]) == nil && target(a, r.frames[d]) == nil)
    check(target(a, Rect(-1, 34, 701, 1006)) == nil)
    check(target(a, Rect(0, 0, 1501, 1040)) == nil)
    check(target(a, Rect(0, 34, 700, 1008)) == first)
    check(target(a, Rect(0, 34, 700, 1009)) == nil)
    check(target(a, Rect(88, 88, 12, 89)) == nil)

    func allowed(_ current: Bool = true, _ foreground: pid_t? = 1024, _ local: Bool = true,
                 _ now: UInt64 = 15, _ selected: ManagedWindow? = nil) -> Bool {
        OutlineState.admits(first, selected: selected ?? a, foreground: foreground, local: local,
                            current: current, started: 1, now: now)
    }
    check(allowed() && !allowed(false) && !allowed(true, nil) && !allowed(true, 1234))
    check(!allowed(true, 1024, false) && !allowed(true, 1024, true, 4, recycled))
    check(!allowed(true, 1024, true, 0) && !allowed(true, 1024, true, 250 * ms + 1))

    // Order is front to back. Unrelated panels may be interspersed if
    // they cannot intersect this window. Missing or stale strips fail.
    let panels: [UInt32] = [21, 22, 23, 24]
    check(OutlineStack(first, owner: 77, panels: [21, 22, 21, 24]) == nil)
    let stackFrames: [UInt32: Rect] = [
        21: Rect(0, 34, 700, 12), 22: Rect(0, 1028, 700, 12),
        23: Rect(0, 46, 2, 982), 24: Rect(698, 46, 2, 982),
        1: frame, 2: r.frames[b]!, 8: Rect(500, 90, 300, 202)
    ]
    func audit(_ order: [UInt32], initial: Bool = false, layer: Int = 0, different: UInt32? = nil,
               stale: UInt32? = nil, wrong: UInt32? = nil, elevated: Bool = false) -> OutlineStack {
        var stack = OutlineStack(first, owner: 77, panels: initial ? [] : panels, elevated: elevated)!
        for id in order {
            stack.visit(id, pid: wrong == id ? 99 : (id > 20 ? 77 : 1024),
                        frame: stale == id ? frame : stackFrames[id]!,
                        layer: different == id ? 2 : (id > 20 ? layer : (elevated ? 1 : 0)))
        }
        return stack
    }
    let clear = audit([2, 1], initial: true)
    let covered = audit([8, 2, 1], initial: true)
    check(clear.plane == .exposed && !clear.verified)
    check(covered.plane == .relative && !covered.verified)
    check(audit([8, 22, 23, 2, 24, 21, 1]).verified)
    check(audit([22, 23, 24, 21, 2, 1], layer: 1).verified)
    check(!audit([21, 8, 22, 23, 24, 1]).verified && !audit([21, 22, 23, 1, 24]).verified)
    check(!audit([22, 23, 24, 1]).verified && !audit(panels).verified)
    check(!audit(panels + [1]).verified && !audit([8] + panels + [1], layer: 1).verified)
    let upper = audit(panels + [1], layer: 2, elevated: true)
    check(upper.plane == .exposedFloat && upper.verified)
    check(!audit(panels + [1], layer: 1, elevated: true).verified)
    check(!audit(panels + [1], layer: 2, different: 1, elevated: true).verified)
    let underPanel = audit([8] + panels + [1], layer: 1, elevated: true)
    check(underPanel.plane == .relativeFloat && underPanel.verified)
    check(!audit(panels + [8, 1], layer: 2, elevated: true).verified)
    let occluded = audit(panels + [8, 1], layer: 1)
    check(occluded.plane == .relative && !occluded.verified)
    check(audit([8] + panels + [1], different: 8).plane == .exposed)
    for panel in panels {
        check(!audit(panels + [1], layer: 1, stale: panel).verified)
        check(!audit(panels + [1], layer: 1, wrong: panel).verified)
        check(!audit(panels + [1], layer: 1, different: panel).verified)
    }
    var levels = OutlineState()
    check(levels.update(first, verified: false, now: 0, plane: clear.plane) == .present)
    check(levels.update(first, verified: true, now: 35 * ms, pressed: true, plane: .exposed) == .keep)
    check(levels.update(first, verified: false, now: 36 * ms, pressed: true, plane: occluded.plane) == .present)
    check(levels.update(first, verified: true, now: 73 * ms, pressed: true, plane: .relative) == .keep)
    check(levels.update(first, verified: false, now: 75 * ms, pressed: true, plane: .exposed) == .present)
    check(levels.update(first, verified: true, now: 110 * ms, plane: .exposed) == .keep)
    check(levels.health.confirmations == 3 && levels.health.holds == 0)
    print("PASS · preflight clear edge, foreign obstruction, mixed levels, safe fallback and recovery during press")

    // A click used to skip the observation and hide the decoration
    // until release. With a live target it may only inspect and repair
    // our own stacking. No focus adoption, floating raise or transfer.
    for shield in [false, true] {
        check(FocusRead(shielded: shield, pressed: true, panels: panels) == .inspect)
        check(FocusRead(shielded: shield, pressed: true, panels: []) == .skip)
        check(FocusRead(shielded: shield, pressed: true, panels: nil) == .skip)
    }
    check(FocusRead(shielded: false, pressed: false, panels: nil) == .reconcile)
    check(FocusRead(shielded: true, pressed: false, panels: nil) == .skip)
    check(FocusRead(shielded: true, pressed: false, panels: []) == .inspect)
    var press = OutlineState()
    check(!press.checkDrag(at: 0))
    check(press.update(first, verified: false, now: 1, pressed: true) == .keep && !press.displayed)
    check(press.update(first, verified: false, now: 2) == .present)
    check(press.update(first, verified: true, now: 34 * ms) == .keep)
    // Hold for longer than the expiry, then select text. Simulate
    // one sample per 650 ms, including a window lifted over the border.
    for i in 1...8 {
        let time = UInt64(i * 650) * ms
        check(press.expire(at: time) == .keep)
        check(press.update(first, verified: true, now: time, pressed: true) == .keep)
        check(press.displayed && press.target == first && press.health.submissions == 1)
    }
    var reads = 0
    for t in 5300..<6300 {
        let now = UInt64(t) * ms
        if press.checkDrag(at: now) {
            reads += 1
            check(press.update(first, verified: true, now: now, pressed: true) == .keep)
        }
    }
    check(reads == 16 && press.displayed && press.health.confirmations == 1)
    check(press.update(first, verified: false, now: 6300 * ms, pressed: true) == .present)
    check(press.update(first, verified: true, now: 6335 * ms, pressed: true) == .keep)
    check(press.update(first, verified: true, now: 6400 * ms) == .keep)
    check(press.health.submissions == 2 && press.health.confirmations == 2 && press.health.holds == 0)
    guard let moved = target(a, Rect(20, 34, 680, 1006)) else { throw FailureAtFocus() }
    check(press.update(moved, verified: false, now: 6500 * ms, pressed: true) == .hide)
    check(press.update(moved, verified: false, now: 6800 * ms, pressed: true) == .keep)
    check(!press.displayed && !press.checkDrag(at: 6900 * ms))
    check(press.update(moved, verified: false, now: 7000 * ms) == .present)
    check(press.expire(at: 8250 * ms) == .hide)
    print("PASS · held focus, long press, text selection, compositor restacking, genuine move and release")

    var state = OutlineState()
    check(state.update(first, verified: false, now: 0) == .present)
    check(state.update(first, verified: false, now: 31 * ms) == .keep)
    check(state.update(first, verified: true, now: 32 * ms) == .keep)
    for n in 33...10_032 { check(state.update(first, verified: true, now: UInt64(n) * ms) == .keep) }
    check(state.health.confirmations == 1 && state.health.submissions == 1)
    check(state.update(first, verified: false, now: 10_033 * ms) == .present)
    check(state.update(first, verified: false, now: 10_065 * ms) == .present)
    check(state.update(first, verified: false, now: 10_097 * ms) == .hide)
    for n in 10_098...20_097 { check(state.update(first, verified: false, now: UInt64(n) * ms) == .keep) }
    check(state.health.holds == 1 && state.health.phase == .withheld && state.health.submissions == 3)
    let result = Progress.sample(WriterReceipt(writes: 0, frames: 1, outline: state.health))
    let data = try Wire.encode(result)
    let report = try JSONDecoder().decode(Progress.self, from: data)
    check(report == result && !String(decoding: data, as: UTF8.self).contains("alias"))

    try r.key(.workspace(11))
    guard let external = target(d) else { throw FailureAtFocus() }
    check(target(a) == nil && external.frame == CGRect(x: -1920, y: 60, width: 1920, height: 1046))
    check(state.update(external, verified: false, now: 21_000 * ms) == .present)
    check(state.expire(at: 22_249 * ms) == .keep && state.expire(at: 22_250 * ms) == .hide)
    check(state.target == nil && state.clear(enabled: false) == .keep && state.health.phase == .disabled)
    try r.key(.workspace(1))
    try r.key(.solo, a)
    check(target(a) != nil && target(b) == nil)
    try r.key(.solo, a)
    try r.key(.fullscreen, a)
    check(target(a) == nil)
    try r.key(.fullscreen, a)
    try r.key(.float, a)
    let free = Rect(100, 244, 545, 392)
    check(target(a, free)?.frame == CGRect(x: 100, y: 404, width: 545, height: 392))
    try r.key(.workspace(10))
    check(r.desk.selection == nil && target(a, free) == nil && target(d) == nil)
    print("PASS · focused lifetime, both banks, empty, solo, floating, stack, supersession, expiry and bounded readback")
}

private struct FailureAtFocus: Error {}
