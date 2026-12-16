import OwnerDesktop
import WindowSession

func checkSettlement() throws {
    let edge = Rect(-1511, 940, 1512, 949), panel = Rect(0, 34, 1512, 948)
    check(!FrameSettlement.needsResize(edge, panel, stream: true))
    check(FrameSettlement.needsResize(edge, panel, stream: false))
    check(FrameSettlement.needsResize(Rect(0, 1, 1512, 950), panel, stream: true))
    var rig = try Rig()
    try rig.finish(.acquire)
    let plan = try rig.propose(.owner(OwnerIntent(.workspace(2))))
    guard let request = plan.writes.first(where: { $0.visible }),
          let parking = plan.writes.first(where: { !$0.visible }) else { fatalError() }
    let work = rig.screens[0].work
    let imported = Rect(work.x, work.y, work.width, work.height + 2)
    let parked = try rig.screens[0].park(imported, avoiding: rig.screens)
    check(Screen.clippedAtEdge(imported, target: work, on: rig.screens))
    check(FrameSettlement.steps(from: parked, to: work, stream: false, revealingOn: rig.screens) == [.position])
    check(!Screen.clippedAtEdge(imported.offset(x: work.x, y: work.y - 2), target: work, on: rig.screens))
    check(!Screen.clippedAtEdge(Rect(work.x, work.y, work.width, work.height + 3), target: work, on: rig.screens))
    let half = Rect(work.x, work.y, work.width, 401)
    check(!Screen.clippedAtEdge(Rect(work.x, work.y, work.width, 403), target: half, on: rig.screens))
    let secondary = rig.screens[1].work
    let spill = Rect(secondary.x, secondary.y, secondary.width + 2, secondary.height)
    check(!Screen.clippedAtEdge(spill, target: secondary, on: rig.screens))
    let correct = request.desired
    let clamped = Rect(correct.x, correct.y, correct.width + 20, correct.height)
    check(FrameSettlement.mismatch(request, actual: clamped, stream: false) == .sizeMismatch)
    check(FrameSettlement.mismatch(request, actual: clamped, stream: true) == .streamMismatch)
    check(FrameSettlement.mismatch(request, actual: correct.offset(x: correct.x + 10, y: correct.y),
                                   stream: false) == .originMismatch)
    check(FrameSettlement.mismatch(request, actual: clamped.offset(x: correct.x + 15, y: correct.y),
                                   stream: false) == .frameMismatch)
    check(FrameSettlement.mismatch(parking, actual: parking.expected, stream: false) == .parkMismatch)
    // The position and the size have distinct postconditions. During
    // shrink a live position may still be the one on the original display.
    let sized = correct.offset(x: request.expected.x, y: request.expected.y)
    check(FrameSettlement.confirms(.size, request: request, observed: sized, screens: rig.screens))
    check(!FrameSettlement.confirms(.position, request: request, observed: sized, screens: rig.screens))
    check(FrameSettlement.intermediate(request, observed: sized, screens: rig.screens))
    let moved = request.expected.offset(x: correct.x, y: correct.y)
    check(FrameSettlement.confirms(.position, request: request, observed: moved, screens: rig.screens))
    check(FrameSettlement.steps(from: Rect(12, 20, 900, 900), to: Rect(40, 23, 600, 600), stream: false)
          == [.size, .position])
    check(FrameSettlement.steps(from: Rect(12, 20, 900, 900), to: Rect(40, 23, 1200, 1200), stream: false)
          == [.position, .size])
    check(FrameSettlement.steps(from: Rect(12, 20, 900, 900), to: Rect(40, 23, 600, 1200), stream: false)
          == [.size, .position, .size])
    let ms: UInt64 = 1_000_000
    var t: UInt64 = 0, attempts = 0, observations = 0
    func pause(_ delay: UInt32) { t += UInt64(delay) * 1_000 }
    func run(_ item: PlacementRequest, target: Rect, revoke: Bool = false, refuse: Bool = false) throws -> Bool {
        t = 0
        attempts = 0
        observations = 0
        return try FrameSettlement.submit(item, step: .position, screens: rig.screens, now: { t }, wait: pause, check: {
            if revoke && t >= 75 * ms { throw TrialError.cancelled }
        }, once: {
            attempts += 1
            if refuse { throw TrialError.writeRefused }
            throw PlatformReply.timedOut
        }, observe: {
            observations += 1
            if t < 110 * ms { throw WMFailure.noReadback }
            return t < 310 * ms ? item.expected : target
        })
    }

    let confirmed = try FrameSettlement.submit(request, step: .size, screens: rig.screens,
                                               now: { t }, wait: pause, check: {},
                                               once: { throw PlatformReply.timedOut }, observe: { sized })
    check(confirmed && t == 0)
    for item in [parking, request] {
        let late = try run(item, target: item.desired)
        check(late && t >= 310 * ms && t < 500 * ms && attempts == 1 && observations < 48)
        refuses { _ = try run(item, target: item.expected) }
        check(attempts == 1 && t < 500 * ms && observations < 48)
        refuses { _ = try run(item, target: item.desired, revoke: true) }
        check(attempts == 1 && t < 100 * ms)
        refuses { _ = try run(item, target: item.desired, refuse: true) }
        check(attempts == 1 && observations == 0)
    }
    t = 0
    refuses {
        try FrameSettlement.read(submitted: true, now: { t }, wait: pause, check: {}) {
            t += 500 * ms // a slow final sample cannot extend the deadline
        }
    }
    t = 0
    refuses {
        try FrameSettlement.read(submitted: false, now: { t }, wait: pause, check: {}) {
            throw WMFailure.noReadback
        }
    }
    check(t < 180 * ms)
    t = 0
    refuses {
        try FrameSettlement.read(submitted: true, now: { t }, wait: pause, check: {}) {
            throw WMFailure.identityChanged
        }
    }
    check(t == 0)
    var interrupted = false
    refuses {
        try FrameSettlement.read(submitted: true, now: { t }, wait: pause, check: {
            if interrupted { throw TrialError.cancelled }
        }) {
            interrupted = true
            throw WMFailure.noReadback
        }
    }
    check(interrupted && t == 0) // new selection while sampling, no retry sleep
    print("PASS · delayed park and return, timed-out write with independent confirmation, mismatch, revocation, no replay")
}
