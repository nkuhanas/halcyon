import DesktopCore
import Delegation
import WindowPlanner
import PlatformSimulator

extension DesktopSession {
    private func currentScope() throws -> LeaseScope {
        let home = Fixture.agent
        guard let display = state.allocations[home], state.visible[display] == home,
              let tree = state.trees[home], tree.space.kind == .allocated,
              !platform.uncertainSpaces.contains(home) else { throw DesktopFault.staleDisplay }
        // Workspace lifetime is independent of its mutable tree version.
        return LeaseScope(
            allocation: currentAttempt + 4, display: display, workspace: home, workspaceGeneration: 5,
            windows: Set(tree.members.map(\.lease)))
    }

    mutating func allocate() throws {
        guard !activeLease, grant == nil, !cleanupPending else { throw DesktopFault.allocationBusy }
        guard tick < Self.duration else { throw DesktopFault.unavailable }
        guard let target = state.panels.values.first(where: { !$0.builtIn }) else { throw DesktopFault.noSecondary }
        guard state.panel(for: state.selected)?.id != target.id else { throw DesktopFault.ownerOnSecondary }
        guard lost == nil else { throw DesktopFault.uncertain }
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
        let expiry = UInt64(min(tick + 100, Self.duration))
        guard let channel = broker.enroll(identity: identity, scope: scope, expires: expiry) else {
            machine = previous
            throw DesktopFault.noGrant
        }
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
        guard let tree = state.trees[Fixture.agent], let first = tree.leaves.first else {
            throw DesktopFault.noGrant
        }
        let editor = Fixture.window(11)
        let side: Side = first == editor ? .right : .left
        let job = try queue(.move(editor, Fixture.agent, side))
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
        let offer = broker.offer(channel, key: key, action: .layout, targets: changes, revision: state.version.revision)
        guard case .admitted(let id) = offer else { throw DesktopFault.allocationBusy }
        return PendingLayout(channel: channel, grant: scope, id: id, proposal: step)
    }

    private mutating func issue(_ job: PendingLayout) throws {
        let scope = try currentScope()
        let targets = try job.proposal.touched(in: scope)
        let available = machine.current(job.proposal)
        let revision = state.version.revision
        var receipt: SimReceipt?
        let reached = broker.dispatch(
            job.channel, id: job.id, current: scope, revision: revision,
            touching: targets, performing: .layout, available: available
        ) {
            receipt = try? machine.submit(job.proposal)
        }
        guard reached else { throw DesktopFault.stalePlan }
        if receipt?.acknowledged == true { broker.acknowledge(job.channel, id: job.id) }
        guard receipt?.outcome == .verified, let checked = try? currentScope(), checked == job.grant,
            broker.verify(job.channel, id: job.id, current: checked, observedRevision: state.version.revision)
        else {
            broker.markUnknown(job.channel, id: job.id)
            record(.unknown, "Agent layout uncertain", "Issued without a verified postcondition. No retry.")
            return
        }
        _ = broker.lookup(job.channel, id: job.id)
        record(.verified, "Agent layout", "\(targets.count) authorized leaves · independent frame readback · no activation")
    }

    mutating func requestForeground() throws {
        let (channel, scope) = try requireLease()
        key += 1
        let reply = broker.offer(
            channel, key: key, action: .focus, targets: scope.windows, revision: state.version.revision)
        if case .denied(let reason) = reply { record(.refused, "Foreground denied", reason.rawValue) }
        else { throw DesktopFault.scopeMismatch }
    }

    mutating func agentModel(suppressReadback: Bool) throws {
        let (channel, scope) = try requireLease()
        let target = Fixture.window(11).lease
        guard let revision = models.confirmed[target] else { throw DesktopFault.unavailable }
        key += 1
        let offer = broker.offer(channel, key: key, action: .editModel, targets: [target], revision: revision)
        guard case .admitted(let id) = offer else { throw DesktopFault.allocationBusy }
        guard broker.dispatch(
            channel, id: id, current: scope, revision: revision, touching: [target], performing: .editModel,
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
            record(.unknown, "Model uncertain", "No verified revision available.")
        }
    }

    mutating func secondLayout(hold: Bool) throws {
        guard waiting == nil else { throw DesktopFault.allocationBusy }
        let job = try queue(.resize(Fixture.window(12), Fixture.agent, Fraction(3, 5)))
        if hold {
            waiting = job
            record(.pending, "Resize queued", "Reserved before the final dispatch check · agent.Q only")
        } else { try issue(job) }
    }

    mutating func revoke(lostDisplay: Bool = false, expired: Bool = false) throws {
        guard let channel = lease, grant != nil else { throw DesktopFault.noGrant }
        if !expired { broker.revoke(channel, reason: lostDisplay ? .displayLost : .revoked) }
        grant = nil
        suspended = false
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
        if lostDisplay {
            // Fencing is final. The separate topology commit can still fail.
            record(.verified, "Grant fenced", "Widget removed · waiting for display readback")
            return
        }
        do {
            try ownerEdit(.suspend(Fixture.agent))
            cleanupPending = false
        } catch {
            record(.unknown, "Grant revoked · cleanup pending",
                   "Widget removed. Check available room, then use Recover. \(error)")
            return
        }
        let title = expired ? "Grant expired" : "Access revoked"
        record(.verified, title, "Widget removed · \(broker.reservations) reserved targets · owner attention preserved")
    }

    mutating func lateCallback() {
        guard let lost, !broker.active(lost.channel) else { return }
        let ack = broker.acknowledge(lost.channel, id: lost.id)
        key += 1
        let replay = broker.offer(lost.channel, key: key, action: .editModel, targets: [lost.target], revision: 1)
        if !ack, case .denied = replay {
            record(.refused, "Late callback fenced", "No dispatch, replay or promotion of the uncertain receipt.")
        }
    }

    mutating func reconcileModel() throws {
        guard let record = lost, !broker.active(record.channel) else { return }
        guard let observed = models.read(record.target), broker.reconcile(
            record.channel, id: record.id, action: .editModel, target: record.target, observedRevision: observed)
        else { throw DesktopFault.uncertain }
        content[11]?.detail = "Task T · revision \(observed)"
        lost = nil
        self.record(.info, "Model reconciled", "Quarantine cleared by fresh readback. The original receipt stays unknown.")
    }
}
