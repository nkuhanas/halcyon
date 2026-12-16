import DesktopCore
import OwnerDesktop
import WindowPlanner

// The native writer and the fault fixtures cross exactly this boundary.
// No simulated port can be selected by a live client.
package protocol FramePort: AnyObject {
    func authorized() throws
    func read(_ expected: Set<ManagedWindow>) throws -> FrameSample
    func submit(_ request: PlacementRequest) throws
    func verified(_ result: FrameSample)
}

package struct Outcome: Sendable {
    package let changed: Int
    package let attention: ManagedWindow?
    package let planNS, dispatchNS, readbackNS: UInt64
    package let firstSubmission: UInt64?
}

package final class Transactions {
    package private(set) var desk: OwnerDesk
    package private(set) var writes = 0
    package private(set) var commits = 0
    package private(set) var visibleSplits = 0
    package private(set) var uncertain = false
    private let port: any FramePort

    package init(_ initial: OwnerDesk, _ port: any FramePort) {
        desk = initial
        self.port = port
    }

    @discardableResult
    package func apply(_ change: DesktopEdit, observeOnly: Bool = false, beforeDispatch: () throws -> Void = {}) throws -> Outcome {
        guard !uncertain else { throw TrialError.unverified }
        try port.authorized()
        var required = desk.members
        if case .arrived(let w, _, _, _) = change { required.insert(w) }
        if case .departed(let lost) = change { required.subtract(lost) }
        let before = try port.read(required)
        let start = Clock.now
        let proposal = try desk.prepare(change, given: before)
        let work = proposal.writes
        if observeOnly && !work.isEmpty { throw WMFailure.refused }
        let planned = Clock.now
        // The full census may have taken several AX round trips. Recheck
        // intent at the boundary while refusal can still be effect-free.
        try beforeDispatch()
        try port.authorized()
        // From the first possible write, failure poisons the session. Do
        // not assume a failed or timed-out AX message had no effect.
        var firstSubmission: UInt64?
        for request in work {
            try port.authorized()
            uncertain = true
            writes += 1
            if firstSubmission == nil { firstSubmission = Clock.now }
            try port.submit(request)
        }
        let sent = Clock.now
        try port.authorized()
        let after = try port.read(required)
        try port.authorized()
        try desk.commit(proposal, observed: after)
        port.verified(after)
        if case .arrived(let new, let slot, _, false) = change,
           desk.exposed(new), let tree = desk.layout.trees[Slot.id(slot)],
           tree.mask == nil, tree.leaves.count >= 2, tree.bounds[new.id] != nil {
            visibleSplits += 1
        }
        commits += 1
        uncertain = false
        return Outcome(changed: work.count, attention: proposal.attention, planNS: planned - start,
                       dispatchNS: sent - planned, readbackNS: Clock.now - sent, firstSubmission: firstSubmission)
    }
}

extension ProofStep {
    package func edit(_ first: ManagedWindow, _ second: ManagedWindow) -> DesktopEdit {
        func key(_ command: Command, _ target: ManagedWindow? = nil) -> DesktopEdit {
            .owner(OwnerIntent(command, target: target))
        }
        switch self {
        case .tile: return .acquire
        case .split:
            return .arrived(second, 1, Placement(direction: .right, anchor: first.id, required: true), floating: false)
        case .swap: return key(.move(.right), first)
        case .solo, .restore: return key(.solo, first)
        case .send: return key(.send(2), second)
        case .reveal: return key(.workspace(2))
        case .back: return key(.send(1), second)
        case .reunite: return key(.workspace(1))
        case .full, .unmask: return key(.fullscreen, first)
        case .float, .retile: return key(.float, second)
        }
    }
}
