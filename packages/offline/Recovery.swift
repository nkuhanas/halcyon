import Delegation
import DesktopCore
import PlatformSimulator

// A hold is tied to both issue IDs, even if the grant has since retired.
// Do not retain a whole prior layout, widget or private model payload.
struct LayoutHold: Sendable {
    let channel: LeaseChannel
    let id: UInt64
    let operation: UInt64
    let scope: LeaseScope
    let affected: [SimIdentity]
    let fence: SimFence

    init(job: PendingLayout) {
        channel = job.channel
        id = job.id
        operation = job.proposal.command.operation
        scope = job.grant
        affected = job.proposal.command.edits.compactMap { $0.before?.id }
        fence = job.proposal.command.fence
    }

    func release(
        before: SimSnapshot, after: SimSnapshot, readback: SimScene, broker: inout DelegationBroker
    ) throws {
        guard before.status.quarantined[operation] != nil,
              before.fence.topology == fence.topology, after.fence.topology == fence.topology,
              before.fence.source.epoch == after.fence.source.epoch,
              before.fence.source.sequence < after.fence.source.sequence,
              after.completeMembership, after.confirmed == readback, !affected.isEmpty
        else { throw RecoveryBlocker(reason: .readbackMissing) }
        // A conflicting sibling must hold the entire edit. Release the group
        // atomically with the independently confirmed compensation.
        var checked = broker
        for identity in affected {
            guard let row = readback.windows.first(where: { $0.id == identity }) else {
                throw RecoveryBlocker(reason: .wrongTarget)
            }
            let evidence = try LeaseEvidence.layout(observedAt: after.fence.source, placement: row.placement(in: scope))
            if let reason = checked.recoveryBlocker(channel, id: id, action: .layout, target: row.target,
                                                    evidence: evidence) {
                throw RecoveryBlocker(reason: reason)
            }
            guard checked.reconcile(channel, id: id, action: .layout, target: row.target, evidence: evidence)
            else { throw RecoveryBlocker(reason: .readbackMissing) }
        }
        broker = checked
    }
}

struct RecoveryBlocker: Error, CustomStringConvertible {
    let reason: LeaseDenial
    var description: String { "Recovery held · \(reason.rawValue). Need fresh matching evidence for every affected target." }
}

extension DesktopSession {
    mutating func recoverEffects() throws {
        if delayedLayout != nil { try finishAgentLayout(abandon: true) }
        let before = platform
        // Simulate exclusive rescue on a value copy. Failed verification
        // preserves both the transaction ledger and every original hold.
        var candidate = machine
        try candidate.recover()
        if let heldLayout {
            try heldLayout.release(before: before, after: candidate.platform.snapshot,
                                   readback: candidate.platform.readback, broker: &broker)
            self.heldLayout = nil
            record(.info, "Layout reconciled", "Fresh readback for every sibling. The original receipt stays unknown.")
        }
        machine = candidate
        retireStaleLayout()
        try reconcileModel()
        guard broker.quarantined == 0 else { throw RecoveryBlocker(reason: .readbackMissing) }
    }
}
