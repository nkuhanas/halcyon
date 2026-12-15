import DesktopCore
import WindowPlanner
import Delegation
import PlatformSimulator

enum DesktopFault: String, Error, Sendable, CustomStringConvertible {
    case noSelection, noSecondary, unavailable, allocationBusy, staleDisplay, noGrant, ownerOnSecondary
    case fixedOutput, uncertain, unsupported, scopeMismatch, stalePlan, presentationMissing, bounded, failedReadback

    var description: String {
        switch self {
        case .noSelection: "Select an eligible window on the active workspace."
        case .noSecondary: "Attach the second simulated display first."
        case .unavailable: "Unavailable in this scenario state. Reset or release the allocation."
        case .allocationBusy: "An allocation, reservation or cleanup is still active."
        case .staleDisplay: "The display attachment or workspace is no longer current."
        case .noGrant: "Allocate an agent workspace to issue this request."
        case .ownerOnSecondary: "Select a laptop workspace before allocating the second display."
        case .uncertain: "Evidence is incomplete. Use Recover before retrying."
        case .fixedOutput: "The simulated display has fixed volume. Speaker controls are unavailable."
        case .unsupported: "The selected window cannot perform that action."
        case .scopeMismatch: "The target is outside the permitted workspace."
        case .stalePlan: "The layout has changed. Discard the earlier request."
        case .presentationMissing: "The terminal instance is no longer present."
        case .bounded: "A request is pending or the fixture limit was reached."
        case .failedReadback: "The requested change could not be verified."
        }
    }
}

extension ManagedWindow {
    var lease: LeaseWindow { LeaseWindow(id: id, birth: birth, pid: process) }
    var simulated: SimIdentity { SimIdentity(window: alias, id: id, pid: process, birth: birth) }
}

extension Panel {
    var simulated: SimDisplay { SimDisplay(number: number, id: id) }
}

extension LayoutState {
    // Convert the entire desired scene, separately from the planner's edit list.
    // R8 diffs against its own ledger and verifies a third, independent readback.
    func simulated() throws -> SimScene {
        var windows: [SimWindow] = []
        windows.reserveCapacity(trees.values.reduce(0) { $0 + $1.members.count })
        try forEachPlacement { row, kind in
            let panel = row.display.flatMap { panels[$0]?.simulated }
            guard (panel == nil) == (row.frame == nil) else { throw DesktopFault.stalePlan }
            let rect = row.frame.map { SimFrame(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
            let suspended = kind == .allocated && panel == nil
            let parked = kind == .internalCandidate
            windows.append(SimWindow(
                id: row.window.simulated, space: row.home, display: panel, frame: rect,
                mode: parked ? .parked : (row.floating ? .float : .tile),
                visibility: suspended ? .suspended : (row.visible ? .visible : .hidden)))
        }
        return SimScene(displays: panels.values.map(\.simulated), windows: windows)
    }
}

package struct Prepared: Sendable {
    package let plan: LayoutPlan
    let observation: LayoutObservation
    let command: SimCommand

    // Validate both sides of every edit, including bystanders affected by a split.
    package func touched(in scope: LeaseScope) throws -> Set<LeaseWindow> {
        guard !command.changesTopology, command.affectedSpaces == [scope.workspace],
            plan.next.allocations[scope.workspace] == scope.display,
            plan.next.version.navigation == observation.base.navigation
        else { throw DesktopFault.scopeMismatch }
        var touched = Set<LeaseWindow>()
        for edit in command.edits {
            guard let old = edit.before, let new = edit.after, old.id == new.id,
                old.space == scope.workspace, new.space == scope.workspace,
                old.display?.id == scope.display, new.display?.id == scope.display
            else { throw DesktopFault.scopeMismatch }
            touched.insert(LeaseWindow(id: old.id.id, birth: old.id.birth, pid: old.id.pid))
        }
        guard !touched.isEmpty, touched.isSubset(of: scope.windows) else { throw DesktopFault.scopeMismatch }
        return touched
    }
}

package struct DesktopMachine: Sendable {
    package private(set) var state: LayoutState
    package private(set) var platform: SimExecutor
    private var issued: UInt64 = 0
    // The bridge retains one delayed proposal for the injected slow adapter.
    // R8 can hold more transactions, but proposals retain the full prior state.
    private var delayed: (step: Prepared, receipt: SimReceipt)?

    package init(seed: LayoutState) throws {
        state = seed
        platform = try SimExecutor(seed: seed.simulated())
    }

    package mutating func prepare(_ edit: LayoutEdit, tick: Tick) throws -> Prepared {
        let snapshot = platform.snapshot
        guard snapshot.status.quality == .verified || snapshot.status.quality == .partial else {
            throw DesktopFault.uncertain
        }
        let affected = edit.affected(in: state)
        guard snapshot.uncertainSpaces.isDisjoint(with: affected) else { throw DesktopFault.uncertain }
        guard platform.confirms(snapshot, covering: affected) else { throw DesktopFault.failedReadback }

        // Build sets directly, then publish a single value per workspace.
        // Repeated optional writeback through TreeEvidence allocates per row.
        var groups: [SpaceID: Set<ManagedWindow>] = [:]
        for row in snapshot.confirmed.windows where affected.contains(row.space) {
            guard let w = state.trees[row.space]?.window(row.id.id), w.simulated == row.id else {
                throw DesktopFault.stalePlan
            }
            groups[row.space, default: []].insert(w)
        }
        var inventory: [SpaceID: TreeEvidence] = [:]
        for id in affected {
            guard let tree = state.trees[id] else { throw PlanError.refused(.missingWorkspace) }
            inventory[id] = TreeEvidence(version: tree.version, members: groups[id] ?? [],
                                         membership: .verified, geometry: .verified)
        }
        var arrivals: [Arrival] = []
        if case .insert(let w, let space, _) = edit { arrivals = [Arrival(w, in: space)] }
        let v = state.version
        guard issued < .max, v.source.sequence < .max else { throw DesktopFault.bounded }
        issued += 1
        let cut = LayoutObservation(
            base: v, stamp: Stamp(epoch: v.source.epoch, sequence: v.source.sequence + 1), tick: tick,
            topology: .verified, visible: Set(state.visible.map { VisibleSlot($0.key, $0.value) }),
            inventory: .trees(inventory), arrivals: arrivals)
        let intent = LayoutIntent(cause: issued, expected: v, edit: edit)
        let plan = try LayoutPlanner.plan(prior: state, observation: cut, intent: intent, policy: state.policy).get()
        let command = try platform.prepare(
            operation: issued, desired: plan.next.simulated(), against: snapshot.fence, covering: affected)
        // The executor may neither omit a changed instance nor widen the request.
        let proposed = Set(plan.changes.compactMap { ($0.after ?? $0.before)?.window.id })
        let actual = Set(command.edits.compactMap { ($0.after ?? $0.before)?.id.id })
        guard proposed == actual else { throw DesktopFault.scopeMismatch }
        return Prepared(plan: plan, observation: cut, command: command)
    }

    func current(_ step: Prepared) -> Bool {
        step.command.fence == platform.snapshot.fence
            && (try? step.plan.applying(to: state, observation: step.observation, policy: state.policy)) != nil
    }

    package mutating func submit(_ step: Prepared, fault: SimFault = .normal) throws -> SimReceipt {
        guard current(step) else { throw DesktopFault.stalePlan }
        if case .delay = fault, delayed != nil { throw DesktopFault.bounded }
        let result = platform.issue(step.command, fault: fault)
        if result.outcome == .pending {
            delayed = (step, result)
        } else if result.outcome == .verified {
            state = try step.plan.applying(to: state, observation: step.observation, policy: state.policy)
        }
        return result
    }

    // Only an exact outstanding issue can complete. Any intervening owner
    // commit invalidates the proposal. Never patch it onto newer logical state.
    package mutating func finish(_ receipt: SimReceipt, authorized: Bool) throws -> SimReceipt {
        guard let held = delayed, held.receipt == receipt else { throw DesktopFault.stalePlan }
        delayed = nil
        guard authorized, let next = try? held.step.plan.applying(
            to: state, observation: held.step.observation, policy: state.policy)
        else { return platform.abandon(receipt) }
        let result = platform.settle(receipt)
        if result.outcome == .verified { state = next }
        return result
    }

    mutating func sourceGap() {
        delayed = nil
        platform.injectSourceGap()
    }

    package mutating func recover() throws {
        if let held = delayed { _ = try finish(held.receipt, authorized: false) }
        if platform.snapshot.status.quality == .stale {
            // Only reseed a known inventory. A mismatch needs explicit adoption.
            try platform.reseed(state.simulated())
        } else {
            try platform.recover()
        }
        guard platform.snapshot.completeMembership, platform.readback == (try state.simulated()) else {
            throw DesktopFault.failedReadback
        }
    }
}
