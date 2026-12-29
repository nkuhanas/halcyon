import DesktopCore
import Delegation
import WindowPlanner
import PlatformSimulator

extension DesktopSession {
    func currentScope(allowPending: Bool = false) throws -> LeaseScope {
        let home = Fixture.agent
        guard let display = state.allocations[home], state.visible[display] == home,
              let tree = state.trees[home], tree.space.kind == .allocated,
              allowPending || !platform.uncertainSpaces.contains(home) else { throw DesktopFault.staleDisplay }
        // Workspace lifetime is independent of its mutable tree version.
        return LeaseScope(
            allocation: currentAttempt + 4, display: display, workspace: home, workspaceGeneration: 5,
            windows: Set(tree.members.map(\.lease)))
    }

    var allocationTarget: Result<Panel, DesktopFault> {
        guard !activeLease, grant == nil, !cleanupPending else { return .failure(.allocationBusy) }
        guard tick <= Int.max - 100 else { return .failure(.bounded) }
        guard let target = state.panels.values.first(where: { !$0.builtIn }) else { return .failure(.noSecondary) }
        guard state.panel(for: state.selected)?.id != target.id else { return .failure(.ownerOnSecondary) }
        guard lost == nil, heldLayout == nil, broker.quarantined == 0, platform.status.quality != .stale
        else { return .failure(.uncertain) }
        return .success(target)
    }

    mutating func allocate() throws {
        let target = try allocationTarget.get()
        // The display reservation and enrollment commit as one owner turn.
        let previous = machine
        try ownerEdit(.allocate(Fixture.agent, target.id))
        currentAttempt += 1
        let scope: LeaseScope
        do { scope = try currentScope() }
        catch { machine = previous; throw error }
        let identity = broker.issueIdentity(
            principal: PrincipalID("A"), project: task.project, task: task.task, attempt: currentAttempt,
            session: SessionID("U.\(currentAttempt)"))
        // A manual enrollment at the end of replay extends the logical clock
        // without resetting identities, receipts or the original input script.
        let end = tick == horizon ? tick + 100 : horizon
        let expiry = UInt64(min(tick + 100, end))
        guard let channel = broker.enroll(identity: identity, scope: scope, expires: expiry) else {
            machine = previous
            throw DesktopFault.noGrant
        }
        horizon = end
        lease = channel
        leaseBaseline = broker.totals
        grant = scope
        suspended = false
        models.introduce(scope.windows)
        broker.publish(channel, current: scope, models: models.confirmed)
        broker.updateWidget(channel, text: "Task T · ready")
        record(.verified, "Workspace allocated", "A\(channel.generation) · agent.Q on display 2 · no global input rights")
    }

    mutating func arrange() throws {
        guard let tree = state.trees[Fixture.agent], let last = tree.leaves.last else {
            throw DesktopFault.noGrant
        }
        // The editor gets a side of its own, so a later resize of the other two can overlap its model edit.
        let window = Fixture.window(13)
        let side: Side = last == window ? .left : .right
        let job = try queue(.move(window, Fixture.agent, side))
        try issue(job)
    }

    package func requireLease() throws -> (LeaseChannel, LeaseScope) {
        guard let channel = lease, broker.active(channel), let grant, grant == (try currentScope()) else {
            throw DesktopFault.noGrant
        }
        return (channel, grant)
    }

    private mutating func queue(_ edit: LayoutEdit) throws -> PendingLayout {
        let (channel, scope) = try requireLease()
        let step = try machine.prepare(edit, tick: UInt64(tick))
        let changes = try step.touched(in: scope)
        key += 1
        let offer = broker.offer(channel, key: key, intent: try step.intent(in: scope), targets: changes, revision: state.version.revision)
        guard case .admitted(let id) = offer else { throw DesktopFault.allocationBusy }
        return PendingLayout(channel: channel, grant: scope, id: id, proposal: step)
    }

    private mutating func issue(_ job: PendingLayout, fault: SimFault = .normal) throws {
        let scope = try currentScope()
        let targets = try job.proposal.touched(in: scope)
        let available = machine.current(job.proposal)
            && machine.platform.refusal(job.proposal.command, fault: fault) == nil
        let revision = state.version.revision
        var receipt: SimReceipt?
        let reached = broker.dispatch(
            job.channel, id: job.id, current: scope, revision: revision,
            touching: targets, performing: try job.proposal.intent(in: scope),
            observedAt: platform.fence.source, available: available
        ) {
            receipt = try? machine.submit(job.proposal, fault: fault)
        }
        guard reached else { throw DesktopFault.stalePlan }
        if let receipt, receipt.outcome == .pending {
            delayedLayout = (job, receipt)
            record(.pending, "Layout issued", "Awaiting independent frame readback.")
            return
        }
        try complete(job, receipt)
    }

    private mutating func complete(_ job: PendingLayout, _ receipt: SimReceipt?) throws {
        let targets = try job.proposal.touched(in: job.grant)
        if receipt?.acknowledged == true { broker.acknowledge(job.channel, id: job.id) }
        guard receipt?.outcome == .verified, let checked = try? currentScope(), checked == job.grant,
            broker.verify(job.channel, id: job.id, current: checked, observedRevision: state.version.revision)
        else {
            broker.markUnknown(job.channel, id: job.id)
            heldLayout = LayoutHold(job: job)
            record(.unknown, "Agent layout uncertain", "\(targets.count) targets held. Use Recover for fresh frames.")
            return
        }
        _ = broker.lookup(job.channel, id: job.id)
        record(.verified, "Agent layout", "\(targets.count) authorized leaves · independent frame readback · no activation")
    }

    package mutating func agentResize(fault: SimFault) throws {
        guard let tree = state.trees[Fixture.agent], let first = tree.leaves.first,
              let parent = tree.parentShare(of: first.id) else { throw DesktopFault.unavailable }
        let share = parent.share == Fraction(3, 5) ? Fraction(2, 5) : Fraction(3, 5)
        try issue(queue(.resize(first, Fixture.agent, share)), fault: fault)
    }

    package mutating func finishAgentLayout(abandon: Bool = false) throws {
        guard let delayed = delayedLayout else { throw DesktopFault.stalePlan }
        delayedLayout = nil
        let job = delayed.job
        let authorized = !abandon && (try? currentScope(allowPending: true)) == job.grant
            && broker.lookup(job.channel, id: job.id)?.status == .issued
            && broker.revalidate(job.channel, current: job.grant)
        let outcome = try machine.finish(delayed.receipt, authorized: authorized)
        try complete(job, outcome)
    }

    // A prepared callback carries its exact platform cut. Once that cut is
    // superseded, retaining reservations cannot lead to a valid handoff.
    mutating func retireStaleLayout() {
        guard let pending = waiting, !machine.current(pending.proposal) else { return }
        waiting = nil
        if broker.cancel(pending.channel, id: pending.id) {
            record(.cancelled, "Queued resize cancelled", "Its source cut changed before dispatch.")
        }
    }

    package mutating func cancelHeld(channel: LeaseChannel, id: UInt64) -> Bool {
        guard broker.cancel(channel, id: id) else { return false }
        if waiting?.id == id { waiting = nil }
        if delayedLayout?.job.id == id { try? finishAgentLayout(abandon: true) }
        return true
    }

    // Used by the synthetic process host to run scoped reads and stream
    // operations on this same sequential owner. No runtime imports this target.
    package mutating func withBroker<T>(_ work: (inout DelegationBroker) throws -> T) rethrows -> T {
        try work(&broker)
    }

    mutating func requestForeground() throws {
        let (channel, scope) = try requireLease()
        key += 1
        let reply = broker.offer(
            channel, key: key, intent: .request(.focus), targets: scope.windows, revision: state.version.revision)
        if case .denied(let reason) = reply { record(.refused, "Foreground denied", reason.rawValue) }
        else { throw DesktopFault.scopeMismatch }
    }

    package mutating func agentModel(suppressReadback: Bool) throws {
        let (channel, scope) = try requireLease()
        let target = Fixture.window(11).lease
        guard let revision = models.confirmed[target] else { throw DesktopFault.unavailable }
        key += 1
        let offer = broker.offer(channel, key: key, intent: .editModel(.increment), targets: [target], revision: revision)
        guard case .admitted(let id) = offer else { throw DesktopFault.allocationBusy }
        guard broker.dispatch(
            channel, id: id, current: scope, revision: revision, touching: [target], performing: .editModel(.increment),
            observedAt: models.source,
            { models.edit(target) }
        ) else { throw DesktopFault.stalePlan }
        if suppressReadback {
            lost = UnconfirmedModel(channel: channel, id: id, target: target)
            record(.pending, "Edit issued", "Acknowledgement and model readback withheld · no blind retry")
        } else if let observed = models.read(target), observed == revision + 1,
            broker.verify(channel, id: id, current: scope, observedRevision: observed)
        {
            _ = broker.lookup(channel, id: id)
            content[11]?.detail = "Task T · revision \(observed)"
            broker.publish(channel, current: scope, models: models.confirmed)
            record(.verified, "Model verified", "Read back revision \(observed) from the agent editor.")
        } else {
            broker.markUnknown(channel, id: id)
            lost = UnconfirmedModel(channel: channel, id: id, target: target)
            record(.unknown, "Model uncertain", "No verified revision available.")
        }
    }

    package mutating func secondLayout(hold: Bool) throws {
        guard waiting == nil else { throw DesktopFault.allocationBusy }
        let job = try queue(.resize(Fixture.window(12), Fixture.agent, Fraction(3, 5)))
        if hold {
            waiting = job
            record(.pending, "Resize queued", "Reserved before the final dispatch check · agent.Q only")
        } else { try issue(job) }
    }

    package mutating func revoke(
        lostDisplay: Bool = false, expired: Bool = false, disconnected: Bool = false, didFence: () -> Void = {}
    ) throws {
        guard let channel = lease, grant != nil else { throw DesktopFault.noGrant }
        if !expired {
            let reason: LeaseDenial = lostDisplay ? .displayLost : disconnected ? .disconnected : .revoked
            broker.revoke(channel, reason: reason, didFence: didFence)
        } else if broker.active(channel) { throw DesktopFault.noGrant }
        grant = nil
        inspectionCursor = nil
        suspended = false
        if delayedLayout != nil { try finishAgentLayout() }
        if let pending = waiting {
            waiting = nil
            let before = platformWrites
            // Resume the held callback after the fence. It must reach no sink.
            do { try issue(pending) }
            catch { record(.cancelled, "Queued resize cancelled", "Revocation won before dispatch.") }
            guard before == platformWrites else { throw DesktopFault.scopeMismatch }
        }
        if lost != nil { record(.unknown, "Effect unknown", "An issued edit lost its acknowledgement. Target quarantined.") }
        cleanupPending = true
        preserveFold = expired || disconnected
        if lostDisplay {
            // Fencing is final. The separate topology commit can still fail.
            record(.verified, "Grant fenced", "Widget removed · waiting for display readback")
            return
        }
        do {
            try ownerEdit(.suspend(Fixture.agent, keepFold: preserveFold))
            cleanupPending = false
        } catch {
            record(.pending, "Grant revoked · cleanup pending",
                   "Widget removed. Use Recover to verify the frames. \(error)")
            return
        }
        let title = expired ? "Grant expired" : "Access revoked"
        let detail = state.standby == nil ? "Widget removed · \(broker.reservations) reserved targets · owner attention preserved"
            : "Bank two stays here. Select a laptop slot to return bank two to the free display."
        record(.verified, title, detail)
    }

    package mutating func lateCallback() {
        guard let lost, !broker.active(lost.channel) else { return }
        let ack = broker.acknowledge(lost.channel, id: lost.id)
        key += 1
        let replay = broker.offer(lost.channel, key: key, intent: .editModel(.increment), targets: [lost.target], revision: 1)
        if !ack, case .denied = replay {
            record(.refused, "Late callback fenced", "No dispatch, replay or promotion of the uncertain receipt.")
        }
    }

    mutating func reconcileModel() throws {
        guard let record = lost else { return }
        broker.markUnknown(record.channel, id: record.id)
        guard state.trees[Fixture.agent]?.members.contains(where: { $0.lease == record.target }) == true
        else { throw RecoveryBlocker(reason: .wrongTarget) }
        let scope = broker.active(record.channel) ? try requireLease().1 : nil
        var surveyed = models
        guard let observed = surveyed.read(record.target), broker.reconcile(
            record.channel, id: record.id, action: .editModel, target: record.target,
            evidence: .model(observedAt: surveyed.source, revision: observed))
        else { throw RecoveryBlocker(reason: .readbackMissing) }
        models = surveyed
        if let scope { broker.publish(record.channel, current: scope, models: models.confirmed) }
        content[11]?.detail = "Task T · revision \(observed)"
        lost = nil
        self.record(.info, "Model reconciled", "Quarantine cleared by fresh readback. The original receipt stays unknown.")
    }
}
