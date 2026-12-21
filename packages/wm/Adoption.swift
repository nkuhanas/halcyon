import DesktopCore
import WindowPlanner

// A checkpoint is a seed for a new, explicitly bounded management domain. It
// doesn't establish that an earlier session knew every window on the machine.
package struct Resident: Sendable {
    package let window: ManagedWindow
    package let slot: Int
    package let frame: Rect
    package let floating: Bool

    package init(_ window: ManagedWindow, slot: Int, frame: Rect, floating: Bool = false) {
        self.window = window
        self.slot = slot
        self.frame = frame
        self.floating = floating
    }
}

extension OwnerDesk {
    package init(session: SessionID, screens: [Screen], visible: [Int], selected: Int,
                 adopting residents: [Resident], focused: ManagedWindow?,
                 banks: [[Int]] = LayoutPolicy.ownerBanks.map { $0.slots.compactMap(Slot.number) },
                 rememberedSlots: [Int]? = nil) throws {
        let slots = Set(banks.joined())
        guard (2...3).contains(banks.count), banks.allSatisfy({ (1...10).contains($0.count) }),
              slots.count == banks.joined().count, slots.isSubset(of: 1...20) else { throw WMFailure.display }
        guard (1...banks.count).contains(screens.count), visible.count == screens.count, visible.contains(selected),
              Set(visible).count == visible.count, visible.allSatisfy(slots.contains) else {
            throw WMFailure.display
        }
        guard residents.count <= Self.limit, residents.allSatisfy({ slots.contains($0.slot) && $0.frame.valid }),
              Set(residents.map(\.window.id)).count == residents.count else { throw WMFailure.incomplete }
        var remembered: [Bank.Role: SpaceID] = [:]
        if let choices = rememberedSlots {
            guard choices.count == banks.count, zip(banks, choices).allSatisfy({ $0.contains($1) }),
                  Set(visible).isSubset(of: choices) else { throw WMFailure.display }
        }
        let roles = Bank.Role.allCases
        for n in rememberedSlots ?? visible {
            guard let bank = banks.firstIndex(where: { $0.contains(n) }),
                  remembered.updateValue(Slot.id(n), forKey: roles[bank]) == nil else { throw WMFailure.display }
        }
        let groups = Dictionary(grouping: residents, by: \.slot)
        var seeds: [WorkspaceTree] = []
        for slot in groups.keys.sorted() {
            if let group = groups[slot] {
                seeds.append(Self.seed(slot, group, focused: focused))
            }
        }
        let policy = LayoutPolicy(banks: zip(roles, banks).map { Bank($0, slots: $1.map(Slot.id)) },
                                  pointerTTL: 300_000_000)
        let layout = try LayoutState(session: session, epoch: 1, policy: policy,
                                     panels: screens.map(\.panel), seeds: seeds, remembered: remembered,
                                     selected: Slot.id(selected))
        guard Set(layout.visible.values) == Set(visible.map(Slot.id)) else { throw WMFailure.display }
        if let focused, !residents.contains(where: { $0.window == focused && $0.slot == selected }) {
            throw WMFailure.focusChanged
        }
        self.init(layout: layout, screens: screens)
        for resident in residents.filter(\.floating).sorted(by: { $0.window.alias < $1.window.alias }) {
            let id = Slot.id(resident.slot)
            try advance(.toggleFloat(resident.window, id), tick: 0)
            guard let panel = layout.panel(for: id) else { throw WMFailure.display }
            floatFrames[resident.window] = try floatingFrame(resident.frame, for: resident.window, on: panel)
        }
    }

    // Cut only within an already assigned home. Recover spatial ordering
    // and proportions where rows separate. Overlap is not evidence of a
    // particular earlier split. Use a stable balanced cut in that case.
    private static func seed(_ slot: Int, _ group: [Resident], focused: ManagedWindow?) -> WorkspaceTree {
        var nodes: [Int: Node] = [:], nextKey = 2
        var stack = [(1, group)]
        while let (key, values) = stack.popLast() {
            if values.count == 1 {
                nodes[key] = .leaf(values[0].window)
                continue
            }
            let width = values.map(\.frame.right).max()! - values.map(\.frame.x).min()!
            let height = values.map(\.frame.bottom).max()! - values.map(\.frame.y).min()!
            let preferred: Axis = width >= height ? .horizontal : .vertical
            var order: [Resident] = []
            var split = values.count / 2, fraction = Fraction.half, axis = preferred
            for candidate in [preferred, preferred == .horizontal ? .vertical : .horizontal] {
                func start(_ r: Resident) -> Int { candidate == .horizontal ? r.frame.x : r.frame.y }
                func end(_ r: Resident) -> Int { candidate == .horizontal ? r.frame.right : r.frame.bottom }
                let sorted = values.sorted { (start($0), $0.window.alias) < (start($1), $1.window.alias) }
                if order.isEmpty { order = sorted }
                var edge = end(sorted[0])
                var best: (index: Int, distance: Int, share: Fraction)?
                let span = candidate == .horizontal ? width : height
                for i in 1..<sorted.count {
                    let cut = edge - start(sorted[0]), cost = abs(cut * 2 - span)
                    if edge <= start(sorted[i]) + 1, cut > 0, cut < span, span <= 1_000_000,
                       cost < (best?.distance ?? Int.max) {
                        best = (i, cost, Fraction(cut, span))
                    }
                    edge = max(edge, end(sorted[i]))
                }
                if let best {
                    order = sorted
                    split = best.index
                    fraction = best.share
                    axis = candidate
                    break
                }
            }
            nodes[key] = .branch(axis, fraction, nextKey, nextKey + 1)
            stack.append((nextKey, Array(order[..<split])))
            stack.append((nextKey + 1, Array(order[split...])))
            nextKey += 2
        }
        let history = group.filter { $0.window == focused }.map(\.window.id)
        return WorkspaceTree(space: Space(Slot.id(slot), .owner), root: 1, nodes: nodes, history: history)
    }
}
