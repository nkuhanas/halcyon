import DesktopCore
import Foundation

func slot(_ i: Int) -> SpaceID { SpaceID("owner.\(i)") }
func policy(ttl: Tick = 100, count: Int = 20) throws -> DesktopPolicy {
    try DesktopPolicy(
        banks: [
            Bank(.laptop, slots: (1...10).map(slot)),
            Bank(.external, slots: (11...count).map(slot)),
        ],
        lifetimes: Dictionary(uniqueKeysWithValues: Facet.allCases.map { ($0, ttl) }))
}
func fresh(_ p: DesktopPolicy) -> Desktop {
    Desktop(policy: p, session: SessionID("example"), provider: SourceID("fixture"))
}
func example(_ t: Tick, focus: Int = 1, occupied: [Int] = [1, 3], visible: [Int] = [1, 11], count: Int = 20)
    -> Observation
{
    let displays = visible.enumerated().map { i, _ in
        PanelSample(UInt32(i + 1), builtIn: i == 0, main: i == 0, x: 100 * i, y: 0, width: 100, height: 80)
    }
    let rows = (1...count).map { i in
        PlacementSample(
            Space(slot(i), .owner), display: visible.count == 1 || i <= 10 ? 1 : 2,
            visible: visible.contains(i))
    }
    let windows = occupied.enumerated().map { i, s in
        WindowSample(UInt64(10 + i), process: 7, incarnation: 8, space: slot(s))
    }
    return Observation(
        version: .value("fake", at: t), displays: .value(displays, at: t),
        placement: .value(rows, at: t), focus: .value(slot(focus), at: t), windows: .value(windows, at: t))
}

@discardableResult func apply(
    _ observation: Observation, _ t: Tick, _ desktop: inout Desktop, sequence: UInt64? = nil
) throws -> Stamp {
    guard let stamp = desktop.begin(at: t, sequence: sequence) else {
        throw Failure.mismatch("missing reservation")
    }
    try check(desktop.begin(at: t) == nil, "two concurrent refreshes")
    try check(desktop.finish(stamp, with: observation, at: t) == nil, "completion rejected")
    return stamp
}

private struct Legacy: Decodable {
    struct View: Codable, Equatable {
        let focused: Int
        let visible, occupied: [Int]
    }
    struct Input: Decodable {
        let kind: String
        let epoch: UInt64
        let sequence: UInt64?
        let view: View?
    }
    struct Expected: Decodable {
        let epoch, sequence: UInt64
        let quality: Quality
        let view: View?
    }
    struct Step: Decodable {
        let input: Input
        let expected: Expected
    }
    let version: Int
    let steps: [Step]
}
func replay() throws {
    let trace = try JSONDecoder().decode(
        Legacy.self, from: fixture("contracts/examples/observations-v1.json"))
    try check(trace.version == 1 && trace.steps.count == 9, "legacy coverage")
    var desk = fresh(try policy())
    for (i, row) in trace.steps.enumerated() {
        let t = Tick(i)
        let input = row.input
        let want = row.expected
        if input.kind == "reconnect" {
            desk.reconnect(at: t)
        } else if input.epoch == desk.epoch, let sequence = input.sequence, sequence > desk.sequence {
            let observation =
                input.view.map { example(t, focus: $0.focused, occupied: $0.occupied, visible: $0.visible) }
                ?? Observation(failure: .timeout)
            try apply(observation, t, &desk, sequence: sequence)
        } else {
            let stamp = Stamp(epoch: input.epoch, sequence: input.sequence ?? 0)
            try check(desk.finish(stamp, with: example(t), at: t) != nil, "late response")
        }
        try check(
            desk.epoch == want.epoch && desk.sequence == want.sequence && desk.quality(at: t) == want.quality,
            "legacy order \(i)")
        let view = desk.project(ViewScope())
        if let v = want.view {
            try check(view.focused == slot(v.focused), "legacy focus")
            try check(
                view.workspaces.filter { $0.visible == true }.map(\.space.id) == v.visible.map(slot),
                "legacy visible")
            try check(
                view.workspaces.filter { ($0.occupied ?? 0) > 0 }.map(\.space.id) == v.occupied.map(slot),
                "legacy occupancy")
        } else {
            try check(view.workspaces.isEmpty && view.focused == nil, "invented view")
        }
    }
    print("PASS · historical observation replay · \(trace.steps.count) steps")
}

func properties() throws {
    let all = ViewScope()
    var suspended = fresh(try policy())
    try apply(example(1), 1, &suspended)
    let original = suspended.project(all)
    suspended.invalidate(at: 2)
    guard let ticket = suspended.begin(at: 3) else { throw Failure.mismatch("pending over sleep") }
    try check(suspended.finish(ticket, with: example(101), at: 101) == nil, "late sample commit")
    let reattached = suspended.project(all)
    try check(
        original.windows.first?.id != reattached.windows.first?.id
            && original.displays.first?.id != reattached.displays.first?.id,
        "expired aliases after hidden timer")
    var d = fresh(try policy())
    let old = try apply(example(1), 1, &d)
    let initial = d.project(all)
    var changed = example(2)
    changed.windows = .value([WindowSample(10, process: 7, incarnation: 9, space: slot(1))], at: 2)
    try apply(changed, 2, &d)
    let next = d.project(all)
    try check(next.windows.count == 1 && next.windows[0].id != initial.windows[0].id, "process reuse")
    try check(d.finish(old, with: example(3), at: 3) == .outOfOrder, "late ticket")
    let scope = ViewScope(spaces: [slot(2)], topology: false, instances: false)
    let restricted = d.project(scope)
    try check(
        restricted.workspaces.count == 1 && restricted.focused == nil && restricted.windows.isEmpty
            && restricted.displays.isEmpty && restricted.workspaces[0].display == nil, "scope leakage")
    var partial = example(3)
    partial.windows = .failed(.timeout)
    try apply(partial, 3, &d)
    try check(
        d.state(.membership, at: 3).quality == .stale && d.state(.focus, at: 3).quality == .verified,
        "field freshness")
    try check(
        d.project(all).windows == next.windows && d.state(.membership, at: 3).lastGoodRevision == 2,
        "lost prior evidence")
    try check(d.expire(at: 103) && !d.expire(at: 104), "expiry edge")
    try check(d.state(.focus, at: 104).reason == .expired, "stale reason")
    d.reconnect(at: 105)
    guard let pending = d.begin(at: 106) else { throw Failure.mismatch("reconnect") }
    try check(d.finish(old, with: example(106), at: 106) == .wrongEpoch, "old epoch")
    d.invalidate(at: 107)
    try check(
        d.finish(pending, with: example(106), at: 108) == nil && d.project(all).windows.isEmpty,
        "invalidated baseline")
    try apply(example(109), 109, &d)
    try check(d.project(all).windows[0].id != initial.windows[0].id, "epoch invalidation")
    var bad = example(110)
    bad.placement = .value(Array(bad.placement.value!.dropLast()), at: 110)
    try apply(bad, 110, &d)
    try check(
        d.state(.placement, at: 110).reason == .missingSlot && d.quality(at: 110) == .partial,
        "missing owner slot")
    bad = example(111)
    bad.windows = .value(bad.windows.value! + bad.windows.value!, at: 111)
    try apply(bad, 111, &d)
    try check(d.state(.membership, at: 111).reason == .duplicateIdentity, "duplicate")
    try apply(example(112, focus: 5), 112, &d)
    try check(d.quality(at: 112) == .conflicting, "invisible focus")
    try apply(example(113, visible: [1]), 113, &d)
    try check(d.quality(at: 113) == .verified && d.project(all).displays.count == 1, "undock")
    var large = fresh(try policy(count: 60))
    var extra = example(1, count: 60)
    let agent = Space(SpaceID("isolated.project"), .allocated)
    extra.placement = .value(
        extra.placement.value! + [PlacementSample(agent, display: 1, visible: false)], at: 1)
    try apply(extra, 1, &large)
    try check(
        large.project(all).workspaces.count == 61 && large.workspace(agent.id, scope: all) != nil,
        "dynamic resources")
    try check(large.quality(at: 101) == .stale, "late read cannot escape expiry")
    print("PASS · identity, age, scope, conflicts, topology and dynamic workspaces")
}

// A line-delimited test driver. It is unreachable from the product.
func oracle() throws {
    let p = try policy()
    var d = fresh(p)
    while let line = readLine() {
        let a = try JSONDecoder().decode([Int].self, from: Data(line.utf8))
        let time = Tick(a[1])
        switch a[0] {
        case 0: d = fresh(p)
        case 1: d.reconnect(at: time)
        case 2, 3:
            if let stamp = d.begin(at: time, sequence: UInt64(a[2])) {
                let f = a[3]
                var v = example(
                    time, focus: f, occupied: Array(a.dropFirst(4)), visible: f <= 10 ? [f, 11] : [1, f])
                if a[0] == 3 {
                    v = Observation(failure: .timeout)
                } else if a[2] % 2 == 1 {
                    v.windows = .value(v.windows.value!.reversed(), at: time)
                    v.placement = .value(v.placement.value!.reversed(), at: time)
                }
                _ = d.finish(stamp, with: v, at: time)
            }
        default: _ = d.expire(at: time)
        }
        let projection = d.project(ViewScope())
        let counts = projection.workspaces.map { String($0.occupied ?? -1) }.joined(separator: ",")
        print(
            d.epoch, d.sequence, d.quality(at: time).rawValue, projection.focused?.rawValue ?? "-",
            counts.isEmpty ? "-" : counts)
    }
}
