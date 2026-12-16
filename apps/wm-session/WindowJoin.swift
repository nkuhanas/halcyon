import OwnerDesktop
import WindowPlanner

/// Match inside one live process only. Rounding is a readback concession:
/// two adjacent, exactly paired windows are not an ambiguous one-point move.
/// Reservations come from *retained* AX handles, never enumeration order,
/// titles, front-to-back order, or the on-disk hints used after a restart.
package enum WindowJoin {
    package struct Pair: Equatable {
        package let index: Int
        package let recheck: Bool
    }

    package static func pair(_ alias: UInt32, rows: [UInt32: Rect], handles: [Rect],
                             retained: [UInt32: Int] = [:]) -> Pair? {
        guard let frame = rows[alias], frame.valid, retained[alias] == nil,
              handles.count <= OwnerDesk.limit, Set(retained.values).count == retained.count else { return nil }
        for (number, index) in retained {
            guard handles.indices.contains(index), let held = rows[number],
                  held == handles[index] else { return nil }
        }
        let used = Set(retained.values)
        let near = handles.indices.filter { handles[$0].matches(frame) }
        let candidates = near.filter { !used.contains($0) }
        let exact = candidates.filter { handles[$0] == frame }
        let choices = exact.isEmpty ? candidates : exact
        guard choices.count == 1, let index = choices.first else { return nil }
        let reverse = rows.filter { $0.value.matches(handles[index]) }
        let available = reverse.filter { retained[$0.key] == nil }
        if !exact.isEmpty {
            // Every overlapping, unbound row and handle needs its own exact
            // counterpart. A torn AX/CG enumeration must not win a tie.
            if near.count > 1 || reverse.count > 1 {
                let peers = candidates.map { handles[$0] }
                guard peers.count == available.count, Set(peers).count == peers.count,
                      Set(peers) == Set(available.values) else { return nil }
            }
        } else {
            // Never guess by proximity if another row or handle could match.
            guard near.count == 1, reverse.count == 1 else { return nil }
        }
        return Pair(index: index, recheck: near.count > 1 || reverse.count > 1)
    }
}
// A new standard window can exactly cover its sibling while the application
// still reports the original as AXFocusedWindow. Capture placement at first
// sight, never authority to raise or activate. Navigation can park the parent
// during the stability interval. A moved or replaced parent cancels the hint.
package struct SiblingOrigin {
    package let anchor: ManagedWindow
    package let slot: Int
    private let alias: UInt64
    private let initial: Rect

    package init?(desk: OwnerDesk, foreground: UInt64?, process: UInt64, alias: UInt64,
                  frame: Rect, sibling: Rect?) {
        guard foreground == process, let anchor = desk.selection, anchor.process == process,
              alias != anchor.alias, let sibling, sibling.matches(frame), desk.exposed(anchor),
              let tree = desk.layout.trees[desk.layout.selected], tree.mask == nil,
              !tree.isFloating(anchor.id) else { return nil }
        self.alias = alias
        self.anchor = anchor
        slot = desk.selected
        initial = frame
    }

    package func accepts(_ id: ManagedWindow, frame: Rect, on desk: OwnerDesk) -> Bool {
        id.process == anchor.process && id.birth == anchor.birth && id.alias == alias
            && frame.matches(initial) && desk.home(anchor) == Slot.id(slot)
            && desk.layout.trees[Slot.id(slot)]?.isFloating(anchor.id) == false
            && desk.layout.trees[Slot.id(slot)]?.mask == nil
    }
}
