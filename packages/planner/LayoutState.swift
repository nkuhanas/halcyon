import DesktopCore

package struct LayoutState: Equatable, Sendable {
    package let policy: LayoutPolicy
    package internal(set) var version: LayoutVersion
    package internal(set) var trees: [SpaceID: WorkspaceTree] = [:]
    package private(set) var panels: [DisplayID: Panel] = [:]
    package private(set) var bindings: [Bank.Role: DisplayID] = [:]
    package private(set) var allocations: [SpaceID: DisplayID] = [:]
    package private(set) var visible: [DisplayID: SpaceID] = [:]
    package private(set) var remembered: [Bank.Role: SpaceID]
    package private(set) var selected: SpaceID
    // Expiry cannot pull the active owner bank off its surviving display.
    package private(set) var standby: DisplayID?
    private var displayWatermark: UInt64 = 0
    private var windowWatermark: UInt64 = 0
    private var aliases: [UInt64: WindowID] = [:]
    private struct Lifetime: Equatable, Sendable {
        let birth: UInt64
        var count: Int
    }
    private var processes: [UInt64: Lifetime] = [:]

    package init(
        session: SessionID, epoch: UInt64, policy: LayoutPolicy, panels: [Panel],
        seeds: [WorkspaceTree] = [], remembered: [Bank.Role: SpaceID] = [:], selected: SpaceID? = nil
    ) throws(PlanError) {
        try policy.validate()
        guard !session.rawValue.isEmpty, epoch > 0 else { throw .refused(.wrongEpoch) }
        version = LayoutVersion(
            session: session, source: Stamp(epoch: epoch, sequence: 0), revision: 1, topology: 1,
            navigation: 0, policy: policy.revision, tick: 0)
        self.policy = policy
        self.selected = selected ?? policy.banks[0].slots[0]
        self.remembered = remembered
        for bank in policy.banks {
            if let choice = remembered[bank.role], !bank.slots.contains(choice) { throw .refused(.scope) }
            self.remembered[bank.role] = remembered[bank.role] ?? bank.slots[0]
        }
        guard let role = policy.role(self.selected) else { throw .refused(.scope) }
        self.remembered[role] = self.selected
        guard seeds.count <= 4096 else { throw .refused(.capacity) }
        var ids = Set<WindowID>()
        for var tree in seeds {
            let id = tree.space.id
            guard !id.rawValue.isEmpty, (policy.role(id) != nil) == (tree.space.kind == .owner),
                trees[id] == nil else { throw .refused(.duplicateIdentity) }
            try tree.validate(version, policy: policy)
            for member in tree.members {
                guard ids.insert(member.id).inserted, aliases[member.alias] == nil else {
                    throw .refused(.duplicateIdentity)
                }
                try track(member)
                windowWatermark = max(windowWatermark, member.id.generation)
            }
            trees[id] = tree
        }
        for slot in policy.banks.flatMap(\.slots) where trees[slot] == nil {
            trees[slot] = WorkspaceTree(space: Space(slot, .owner))
        }
        guard trees.count <= 4096, ids.count <= 16_384 else { throw .refused(.capacity) }
        try setPanels(panels)
        for key in trees.keys.sorted() {
            let panel = panel(for: key)
            _ = try trees[key]?.layout(on: panel, policy: policy)
        }
    }

    package func panel(for id: SpaceID) -> Panel? {
        if let role = policy.role(id), let ref = bindings[role] { return panels[ref] }
        if let ref = allocations[id] { return panels[ref] }
        return nil
    }

    package func placed(_ window: ManagedWindow, in space: SpaceID) -> PlacedWindow? {
        guard let tree = trees[space], tree.window(window.id) == window else { return nil }
        return projection(of: tree).place(window)
    }

    // Resolve the binding once per tree. A suspended tree can retain private
    // geometry on its last panel without publishing it as current placement.
    struct Projection {
        let tree: WorkspaceTree
        let panel: Panel?
        let visible: Bool
        let inset: Int

        // Only for an exact member of this tree.
        func place(_ window: ManagedWindow) -> PlacedWindow {
            let mask = tree.mask
            var frame: PixelRect?
            if let panel {
                frame = tree.bounds[window.id]
                if mask?.target == window.id {
                    frame = mask == .fullscreen(window.id) ? panel.usable : try? panel.usable.inset(inset)
                }
            }
            return PlacedWindow(
                window: window, home: tree.space.id, display: panel?.id, displayNumber: panel?.number, frame: frame,
                visible: visible && (mask == nil || mask?.target == window.id), floating: tree.isFloating(window.id))
        }
    }

    func projection(of tree: WorkspaceTree) -> Projection {
        let space = tree.space.id
        let panel = panel(for: space)
        return Projection(tree: tree, panel: panel, visible: panel.map { visible[$0.id] == space } == true,
                          inset: policy.inset)
    }

    package func forEachPlacement(_ visit: (PlacedWindow, SpaceKind) throws -> Void) rethrows {
        for tree in trees.values where !tree.members.isEmpty {
            let context = projection(of: tree)
            for w in tree.members { try visit(context.place(w), tree.space.kind) }
        }
    }

    // Pending arrivals belong to one observation cut. A second pending
    // lifetime for a PID invalidates that cut even if the requested ID matches.
    func validatePending(_ arrivals: [Arrival]) throws(PlanError) {
        guard arrivals.count <= 256 else { throw .refused(.capacity) }
        var seen = Set<WindowID>(), numbers = Set<UInt64>()
        var pending: [UInt64: UInt64] = [:]
        for arrival in arrivals {
            let w = arrival.window
            try w.validate(version)
            guard seen.insert(w.id).inserted, numbers.insert(w.alias).inserted else {
                throw .refused(.ambiguousTarget)
            }
            guard aliases[w.alias] == nil, w.id.generation > windowWatermark,
                (processes[w.process]?.birth ?? pending[w.process] ?? w.birth) == w.birth
            else { throw .refused(.staleIdentity) }
            pending[w.process] = w.birth
        }
    }

    mutating func register(_ w: ManagedWindow) throws(PlanError) {
        guard aliases.count < 16_384 else { throw .refused(.capacity) }
        guard w.id.generation > windowWatermark, aliases[w.alias] == nil else { throw .refused(.staleIdentity) }
        windowWatermark = w.id.generation
        try track(w)
    }

    private mutating func track(_ w: ManagedWindow) throws(PlanError) {
        var lifetime = processes[w.process] ?? Lifetime(birth: w.birth, count: 0)
        guard lifetime.birth == w.birth else { throw .refused(.staleIdentity) }
        lifetime.count += 1
        processes[w.process] = lifetime
        aliases[w.alias] = w.id
    }

    mutating func retire(_ w: ManagedWindow) {
        aliases[w.alias] = nil
        processes[w.process]?.count -= 1
        if processes[w.process]?.count == 0 { processes[w.process] = nil }
    }

    mutating func navigate(_ slot: SpaceID) throws(PlanError) {
        guard let role = policy.role(slot), let panel = bindings[role] else { throw .refused(.scope) }
        remembered[role] = slot
        visible[panel] = slot
        selected = slot
    }

    mutating func setPanels(_ screens: [Panel]) throws(PlanError) {
        guard !screens.isEmpty else { throw .needsEvidence(.displayLoss) }
        guard screens.count <= 64, screens.filter(\.main).count == 1,
            Set(screens.map(\.number)).count == screens.count, Set(screens.map(\.id)).count == screens.count
        else { throw .refused(.topology) }
        var next: [DisplayID: Panel] = [:]
        for screen in screens.sorted(by: { $0.id.generation < $1.id.generation }) {
            guard screen.id.session == version.session, screen.id.epoch == version.source.epoch else {
                throw .refused(.wrongEpoch)
            }
            guard screen.usable.valid, screen.number != 0, (1...8).contains(screen.scale) else {
                throw .refused(.geometry)
            }
            if let previous = panels[screen.id] {
                guard previous.model == screen.model, previous.builtIn == screen.builtIn else {
                    throw .refused(.staleIdentity)
                }
            } else if screen.id.generation <= displayWatermark {
                throw .refused(.staleIdentity)
            }
            next[screen.id] = screen
        }
        panels = next
        displayWatermark = max(displayWatermark, screens.map(\.id.generation).max() ?? 0)
        allocations = allocations.filter {
            guard let panel = panels[$0.value] else { return false }
            return !panel.main && !panel.builtIn
        }
        try rebind()
    }

    mutating func allocate(_ id: SpaceID, to panel: DisplayID?, keepFold: Bool = false) throws(PlanError) {
        guard trees[id]?.space.kind == .allocated else { throw .refused(.scope) }
        if let panel {
            guard let screen = panels[panel], !screen.builtIn, !screen.main, allocations[id] == nil,
                !allocations.values.contains(panel) else { throw .refused(.scope) }
        } else if allocations[id] == nil { throw .refused(.suspended) }
        let released = allocations[id]
        allocations[id] = panel
        if keepFold, panel == nil, let released, standby == nil,
           bindings[.laptop] == bindings[.external], policy.role(selected) == .external {
            visible[released] = nil
            standby = released
            return
        }
        try rebind()
    }

    private func choose(_ candidates: [Panel], _ role: Bank.Role) throws(PlanError) -> DisplayID {
        if candidates.count == 1 { return candidates[0].id }
        if let current = bindings[role], candidates.contains(where: { $0.id == current }) { return current }
        throw .needsEvidence(.displayBinding)
    }

    private mutating func rebind() throws(PlanError) {
        standby = nil
        let reserved = Set(allocations.values)
        let available = panels.values.filter { !reserved.contains($0.id) }
        guard !available.isEmpty else { throw .needsEvidence(.displayLoss) }
        let builtIn = available.filter(\.builtIn)
        let mains = available.filter(\.main)
        let laptop = try choose(!builtIn.isEmpty ? builtIn : (!mains.isEmpty ? mains : available), .laptop)
        let others = available.filter { $0.id != laptop }
        var next: [Bank.Role: DisplayID] = [.laptop: laptop]
        if policy.banks.count == 2 {
            let preferred = others.filter { p in policy.externalPrefix.map { p.model.hasPrefix($0) } == true }
            let secondary = others.filter { !$0.main }
            next[.external] = others.isEmpty ? laptop : try choose(
                !preferred.isEmpty ? preferred : (!secondary.isEmpty ? secondary : others), .external)
        } else {
            // Left to right, then top to bottom. Pixel origins divide back to points exactly.
            let ordered = others.sorted { a, b in
                (a.usable.x / a.scale, a.usable.y / a.scale, a.number) < (b.usable.x / b.scale, b.usable.y / b.scale, b.number)
            }
            for (i, bank) in policy.banks.dropFirst().enumerated() {
                next[bank.role] = ordered.isEmpty ? laptop : ordered[min(i, ordered.count - 1)].id
            }
        }
        bindings = next
        let previous = visible
        visible = [:]
        for display in Set(next.values) {
            let roles = policy.banks.map(\.role).filter { next[$0] == display }
            if roles.count == 1 {
                visible[display] = remembered[roles[0]]
                continue
            }
            // A folded display keeps what it showed, else the selection if it belongs here.
            let policy = policy
            let hosted = { (slot: SpaceID) in policy.role(slot).map(roles.contains) == true }
            visible[display] = previous[display].flatMap { hosted($0) ? $0 : nil }
                ?? (hosted(selected) ? selected : remembered[roles[0]])
        }
        if !visible.values.contains(selected) {
            selected = visible[laptop] ?? policy.banks[0].slots[0]
        }
        for (key, ref) in allocations { visible[ref] = key }
    }
}
