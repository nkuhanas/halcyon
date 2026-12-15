import DesktopCore

package enum LayoutPlanner {
    package static func plan(
        prior: LayoutState, observation: LayoutObservation, intent: LayoutIntent, policy: LayoutPolicy
    ) -> Result<LayoutPlan, PlanError> {
        do {
            let affected = try validate(prior, observation, intent, policy)
            var step = Transition(state: prior, cut: observation)
            try step.edit(intent.edit, affected)
            step.state.version.source = observation.stamp
            step.state.version.tick = observation.tick
            step.state.version.revision += 1
            return .success(LayoutPlan(
                intent: intent, next: step.state, changes: differences(prior, step.state, affected, step.localChanges),
                notes: step.notes, side: step.side, prior: prior, input: observation))
        } catch { return .failure(error) }
    }

    private static func validate(
        _ prior: LayoutState, _ cut: LayoutObservation, _ intent: LayoutIntent, _ policy: LayoutPolicy
    ) throws(PlanError) -> [SpaceID] {
        let version = prior.version
        guard cut.schema == 1 else { throw .refused(.schema) }
        guard policy == prior.policy else { throw .refused(.policy) }
        guard cut.base.session == version.session, cut.base.source.epoch == version.source.epoch,
            cut.stamp.epoch == version.source.epoch else { throw .refused(.wrongEpoch) }
        guard cut.base == version, intent.expected == version else { throw .refused(.stalePlan) }
        guard intent.cause > 0, cut.tick >= version.tick, cut.stamp.sequence > version.source.sequence else {
            throw .refused(.outOfOrder)
        }
        guard cut.stamp.sequence - version.source.sequence == 1 else { throw .needsEvidence(.outOfOrder) }
        guard version.revision < .max, version.navigation < .max, version.topology < .max else {
            throw .refused(.capacity)
        }
        guard cut.topology != .conflicting else { throw .refused(.conflictingVisibility) }
        guard cut.topology == .verified else { throw .needsEvidence(.topology) }
        guard cut.visible.count == prior.visible.count,
            cut.visible.allSatisfy({ prior.visible[$0.display] == $0.space }) else {
            throw .refused(.conflictingVisibility)
        }
        guard case .trees(let evidence) = cut.inventory else { throw .needsEvidence(.completeMembership) }
        if !cut.arrivals.isEmpty { try prior.validatePending(cut.arrivals) }
        let affected = intent.edit.affected(in: prior).sorted()
        for id in affected {
            guard let tree = prior.trees[id] else { throw .refused(.missingWorkspace) }
            guard tree.version < .max else { throw .refused(.capacity) }
            guard let record = evidence[id] else { throw .needsEvidence(.completeMembership) }
            guard record.version == tree.version else { throw .refused(.treeVersion) }
            guard record.membership != .conflicting else { throw .refused(.conflictingMembership) }
            guard record.membership == .verified else { throw .needsEvidence(.completeMembership) }
            guard record.members == tree.members else { throw .refused(.conflictingMembership) }
            guard record.geometry == .verified else { throw .needsEvidence(.geometry) }
        }
        return affected
    }

    private static func differences(
        _ before: LayoutState, _ after: LayoutState, _ ids: [SpaceID], _ localChanges: [ManagedWindow]?
    ) -> [WindowEdit] {
        if let localChanges, ids.count == 1 {
            return localChanges.sorted { $0.id.generation < $1.id.generation }.compactMap { w in
                let a = before.placed(w, in: ids[0]), b = after.placed(w, in: ids[0])
                return a == b ? nil : WindowEdit(before: a, after: b)
            }
        }
        // Join both ends of a send into a single edit keyed by the exact lifetime.
        var edits: [WindowID: WindowEdit] = [:]
        for id in ids {
            guard let old = before.trees[id], let new = after.trees[id] else { continue }
            if old.members.isEmpty && new.members.isEmpty { continue }
            let left = before.projection(of: old), right = after.projection(of: new)
            if old.version == new.version && left.panel == right.panel && left.visible == right.visible { continue }
            let unchanged = old.members == new.members
            for w in old.members {
                let a = left.place(w)
                let b = unchanged || new.members.contains(w) ? right.place(w) : nil
                if a != b { edits[w.id] = WindowEdit(before: a, after: b ?? edits[w.id]?.after) }
            }
            if !unchanged {
                for w in new.members where !old.members.contains(w) {
                    edits[w.id] = WindowEdit(before: edits[w.id]?.before, after: right.place(w))
                }
            }
        }
        return edits.keys.sorted { $0.generation < $1.generation }.compactMap { edits[$0] }
    }
}

extension LayoutEdit {
    package func affected(in state: LayoutState) -> Set<SpaceID> {
        switch self {
        case .screens, .suspend, .allocate:
            var spaces = Set(state.policy.banks.flatMap(\.slots))
            spaces.formUnion(state.allocations.keys)
            if case .allocate(let id, _) = self { spaces.insert(id) }
            if case .suspend(let id, _) = self { spaces.insert(id) }
            return spaces
        case .navigate(let id), .pick(_, let id):
            var spaces = Set([id, state.selected])
            if let panel = state.panel(for: id), let visible = state.visible[panel.id] { spaces.insert(visible) }
            return spaces
        case .send(_, let from, let to, _): return [from, to]
        case .insert(_, let id, _), .resize(_, let id, _), .move(_, let id, _), .focus(_, let id, _),
             .toggleFloat(_, let id), .toggleFullscreen(_, let id), .toggleSolo(_, let id), .remove(_, let id):
            return [id]
        }
    }
}

private struct Transition {
    var state: LayoutState
    let cut: LayoutObservation
    var notes: [PlanNote] = []
    var side: Side?
    var localChanges: [ManagedWindow]?

    private func checked(_ id: SpaceID, _ w: ManagedWindow? = nil) throws(PlanError) -> WorkspaceTree {
        guard let tree = state.trees[id] else { throw .refused(.missingWorkspace) }
        guard tree.space.kind == .owner || tree.space.kind == .allocated else { throw .refused(.scope) }
        guard state.panel(for: id) != nil else { throw .refused(.suspended) }
        if let w, tree.window(w.id) != w { throw .refused(.staleIdentity) }
        return tree
    }

    private mutating func save(_ input: WorkspaceTree, reflow: Bool = true) throws(PlanError) {
        var tree = input
        if reflow, try tree.layout(on: state.panel(for: tree.space.id), policy: state.policy) {
            notes.append(.minimumClamped)
        }
        // A floating surface may fit the full display but exceed the
        // inset solo area. Recheck overlays on entry and on every reflow.
        if let mask = tree.mask, let panel = state.panel(for: tree.space.id) {
            guard let target = tree.window(mask.target) else { throw .refused(.staleIdentity) }
            let frame = mask == .solo(mask.target) ? try panel.usable.inset(state.policy.inset) : panel.usable
            guard frame.fits(target.minimum) else { throw .refused(.infeasible) }
        }
        tree.version += 1
        state.trees[tree.space.id] = tree
    }

    mutating func edit(_ edit: LayoutEdit, _ affected: [SpaceID]) throws(PlanError) {
        let policy = state.policy
        switch edit {
        case .insert(let w, let id, let placement):
            var tree = try checked(id)
            guard let arrival = cut.arrivals.first(where: { $0.window.alias == w.alias || $0.window.id == w.id })
            else { throw .needsEvidence(.missingArrival) }
            guard arrival.space == id, arrival.window == w else { throw .refused(.staleIdentity) }
            guard arrival.eligible else { throw .refused(.joinDenied) }
            try state.register(w)
            side = try tree.insert(w, using: placement, cut: cut, policy: policy, notes: &notes)
            try save(tree)
        case .remove(let w, let id):
            var tree = try checked(id, w)
            _ = try tree.remove(w, policy: policy)
            state.retire(w)
            try save(tree)
        case .send(let w, let from, let to, let placement):
            guard from != to, policy.role(from) != nil, policy.role(to) != nil else { throw .refused(.scope) }
            var source = try checked(from, w)
            var dest = try checked(to)
            if var f = try source.remove(w, policy: policy) {
                // A send preserves floating size and offset. Required
                // destination evidence still has to name an eligible tile.
                _ = try dest.resolveAnchor(placement, notes: &notes)
                f.restore = nil
                dest.addFloat(f)
            } else {
                side = try dest.insert(w, using: placement, cut: cut, policy: policy, notes: &notes)
            }
            try save(source)
            try save(dest)
        case .resize(let w, let id, let share):
            var tree = try checked(id, w)
            let partial = try tree.resize(w, to: share, policy: policy)
            if partial.clamped { notes.append(.minimumClamped) }
            localChanges = partial.leaves
            try save(tree, reflow: false)
        case .move(let w, let id, let toward), .focus(let w, let id, let toward):
            var tree = try checked(id, w)
            let move = edit == .move(w, id, toward)
            localChanges = try tree.directional(w, toward, move: move, policy: policy)
            if !move, tree.space.kind == .owner {
                guard id == state.selected else { throw .refused(.scope) }
                state.version.navigation += 1
            }
            try save(tree, reflow: false)
        case .pick(let w, let id):
            var tree = try checked(id, w)
            guard tree.mask == nil || tree.mask?.target == w.id else { throw .refused(.masked) }
            if tree.space.kind == .owner {
                try state.navigate(id)
                state.version.navigation += 1
            }
            tree.select(w.id)
            try save(tree, reflow: false)
        case .toggleFloat(let w, let id):
            var tree = try checked(id, w)
            if try tree.toggleFloat(w, policy: policy) { notes.append(.reanchored) }
            try save(tree)
        case .toggleSolo(let w, let id), .toggleFullscreen(let w, let id):
            var tree = try checked(id, w)
            let mode: Mask = edit == .toggleSolo(w, id) ? .solo(w.id) : .fullscreen(w.id)
            guard tree.mask == nil || tree.mask == mode else { throw .refused(.masked) }
            tree.mask = tree.mask == mode ? nil : mode
            try save(tree, reflow: false)
        case .navigate(let id):
            try state.navigate(id)
            state.version.navigation += 1
        case .screens, .allocate, .suspend:
            let previous = state
            switch edit {
            case .screens(let panels): try state.setPanels(panels)
            case .allocate(let id, let display): try state.allocate(id, to: display)
            case .suspend(let id, let keepFold): try state.allocate(id, to: nil, keepFold: keepFold)
            default: throw .refused(.topology)
            }
            if state.allocations.count < previous.allocations.count { notes.append(.displaySuspended) }
            for id in affected where state.panel(for: id) != previous.panel(for: id) {
                if let tree = state.trees[id] { try save(tree) }
            }
            state.version.topology += 1
            if state.standby == nil { state.version.navigation += 1 }
        }
    }
}
