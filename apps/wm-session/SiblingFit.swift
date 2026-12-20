import OwnerDesktop
import WindowPlanner

// A constraint discovered on one window of a new pair: the existing leaf
// or the newcomer. This is a new plan for one acknowledged pair, never a
// looser geometry verification rule.
struct SiblingFit {
    let edit: DesktopEdit
    let floating: Bool
    private let resident, newcomer: ManagedWindow
    private let restored, added: Rect

    // Each observed correction must fit the original leaf exactly. Refuse
    // even a valid-looking plan if the planner would change another tile.
    func permits(_ plan: PendingLayout, screens: [Screen]) -> Bool {
        guard plan.writes.allSatisfy({ $0.window == resident || $0.window == newcomer }),
              let first = plan.placements.first(where: { $0.window == resident }),
              let second = plan.placements.first(where: { $0.window == newcomer }),
              first.visible, second.visible, first.desired == restored, second.desired == added
        else { return false }
        return !floating || second.verified(second.expected, screens: screens)
    }

    static func resolve(in desk: OwnerDesk, slot: Int, panel: Screen, arrival: PlacementRequest,
                        before: FrameSample, after: FrameSample,
                        sent: [ManagedWindow: PlacementRequest]) -> Self? {
        let new = arrival.window
        let home = Slot.id(slot)
        let others = sent.values.filter { $0.window != new }
        guard let tree = desk.layout.trees[home], tree.mask == nil,
              others.count == 1, let peer = others.first, peer.visible,
              desk.home(peer.window) == home, !tree.isFloating(peer.window.id),
              let pixels = tree.bounds[peer.window.id], let initial = before.frames[peer.window],
              let actual = after.frames[peer.window], actual.valid,
              let added = after.frames[new], added.valid,
              sent[new] == arrival || (sent[new] == nil && before.frames[new] == added),
              after.frames.allSatisfy({ window, frame in
                  window == new || window == peer.window || before.frames[window] == frame
              }) else { return nil }
        // Exactly one of the pair refused its proposal. A newcomer that refused must have been sent it.
        let residentFits = peer.verified(actual, screens: desk.screens)
        guard residentFits != arrival.verified(added, screens: desk.screens), !residentFits || sent[new] == arrival
        else { return nil }

        let box = panel.points(pixels)
        guard initial.matches(box) || Screen.clippedAtEdge(initial, target: box, on: desk.screens) else { return nil }
        let existing = peer.desired, incoming = arrival.desired
        // Map both axes onto one interval. Require the two proposed
        // rectangles to partition the precise original pre-insertion leaf.
        let horizontal = existing.x != incoming.x
        let start = horizontal ? box.x : box.y
        let end = horizontal ? box.right : box.bottom
        let near = horizontal ? incoming.x < existing.x : incoming.y < existing.y
        func region(_ low: Int, _ high: Int) -> Rect {
            horizontal ? Rect(low, box.y, high - low, box.height) : Rect(box.x, low, box.width, high - low)
        }
        let boundary = horizontal ? (near ? incoming.right : incoming.x) : (near ? incoming.bottom : incoming.y)
        guard start < boundary, boundary < end,
              existing == (near ? region(boundary, end) : region(start, boundary)),
              incoming == (near ? region(start, boundary) : region(boundary, end)) else { return nil }

        // The window that refused keeps its own side of the leaf at the size it enforced.
        let got = residentFits ? added : actual, asked = residentFits ? incoming : existing
        let span = horizontal ? got.width : got.height
        let proposed = horizontal ? asked.width : asked.height
        guard span > proposed + 1, span <= end - start else { return nil }
        let cut = near != residentFits ? end - span : start + span
        let retained = near ? region(cut, end) : region(start, cut)
        let remainder = near ? region(start, cut) : region(cut, end)
        let enforced = residentFits ? remainder : retained
        let atRequest = enforced.offset(x: asked.x, y: asked.y)
        // macOS can clamp the size at the requested origin or keep the
        // opposite edge on screen. Do not absorb unrelated motion or drift.
        guard got.matches(atRequest) || got.matches(enforced)
                || Screen.clippedAtEdge(got, target: enforced, on: desk.screens) else { return nil }
        let side: Side = horizontal ? (near ? .left : .right) : (near ? .up : .down)
        let anchor = Placement(direction: side, anchor: peer.window.id, required: true)
        let flexible = residentFits ? retained : remainder
        // Do not produce a tile below the discovery floor. Keep the
        // verified new frame as a float and reverse just the original leaf.
        if flexible.width < 120 || flexible.height < 80 {
            guard !residentFits, added.intersection(panel.work) == added.width * added.height else { return nil }
            return Self(edit: .arrived(new, slot, anchor, floating: true), floating: true,
                        resident: peer.window, newcomer: new, restored: box, added: added)
        }
        let low = cut * panel.panel.scale - (horizontal ? pixels.x : pixels.y)
        let total = horizontal ? pixels.width : pixels.height
        guard 0 < low && low < total else { return nil }
        let edit = DesktopEdit.arrived(new, slot, anchor, floating: false, share: Fraction(low, total))
        return Self(edit: edit, floating: false, resident: peer.window, newcomer: new,
                    restored: retained, added: remainder)
    }
}
