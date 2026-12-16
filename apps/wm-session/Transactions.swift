import DesktopCore
import OwnerDesktop
import WindowPlanner

// The native writer and the fault fixtures cross exactly this boundary.
// No simulated port can be selected by a live client.
package protocol FramePort: AnyObject {
    func authorized() throws
    func read(_ expected: Set<ManagedWindow>, confirming: [ManagedWindow: PlacementRequest],
              checking: () throws -> Void) throws -> FrameSample
    func submit(_ request: PlacementRequest, beforeFirstWrite: () throws -> Void) throws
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

    // An acknowledged absolute move can be overtaken between windows or
    // during readback. Carry only those submissions into the next census.
    // A failed/ambiguous write never creates a continuation.
    private struct Redirect {
        var original: [ManagedWindow: Rect] = [:]
        var sent: [ManagedWindow: PlacementRequest] = [:]
    }
    private var redirect: Redirect?
    private struct NewDestination: Error {}

    @discardableResult
    package func apply(_ change: DesktopEdit, observeOnly: Bool = false,
                       beforeDispatch: () throws -> Void = {}) throws -> Outcome {
        guard !uncertain else { throw TrialError.unverified }
        var history = Redirect()
        return try perform(change, observeOnly: observeOnly, history: &history, current: { true },
                           beforeDispatch: beforeDispatch)
    }

    // Only absolute navigation can replace an in-progress navigation.
    // In particular a close, send, launch or tile cannot inherit its effects.
    package func navigate(_ slot: Int, current: () -> Bool,
                          beforeDispatch: () throws -> Void = {}) throws -> Outcome? {
        guard !uncertain || redirect != nil else { throw TrialError.unverified }
        var history = redirect ?? Redirect()
        redirect = nil
        do {
            return try perform(.owner(OwnerIntent(.workspace(slot))), observeOnly: false,
                               history: &history, current: current, beforeDispatch: beforeDispatch)
        } catch is NewDestination {
            if uncertain { redirect = history }
            return nil
        } catch is WindowTransition where uncertain {
            // Membership cannot be edited out from under unresolved writes.
            throw TrialError.interruptedLayout
        } catch is PlanError where uncertain {
            throw TrialError.unverified
        } catch WMFailure.focusChanged where uncertain {
            throw TrialError.unverified
        }
    }

    // Focus discovery has no geometry effects. Yield its census immediately
    // when the owner has selected a destination.
    func notice(_ item: ManagedWindow, current: () -> Bool) throws -> Bool {
        guard !uncertain else { throw TrialError.unverified }
        var history = Redirect()
        do {
            _ = try perform(.noticed(item), observeOnly: true, history: &history,
                            current: current, beforeDispatch: {})
            return true
        } catch is NewDestination { return false }
    }

    private func perform(_ change: DesktopEdit, observeOnly: Bool, history: inout Redirect,
                         current: () -> Bool, beforeDispatch: () throws -> Void) throws -> Outcome {
        func check() throws {
            guard current() else { throw NewDestination() }
        }
        try port.authorized()
        try check()
        var required = desk.members
        if case .arrived(let w, _, _, _) = change { required.insert(w) }
        if case .departed(let lost) = change { required.subtract(lost) }
        let before = try port.read(required, confirming: [:], checking: check)
        try check()
        let start = Clock.now
        let proposal = try desk.prepare(change, given: before, beforeRedirection: history.original)
        // A fresh AX + WindowServer cut is the only source of current
        // positions. Do not send an already issued, identical effect twice.
        let work = proposal.writes.filter { request in
            guard let last = history.sent[request.window] else { return true }
            return last.desired != request.desired || last.visible != request.visible
        }
        if observeOnly && !work.isEmpty { throw WMFailure.refused }
        let planned = Clock.now
        try check()
        try beforeDispatch()
        try port.authorized()
        var firstSubmission: UInt64?
        for request in work {
            try port.authorized()
            try check()
            // AX validation may block too. Recheck at the last boundary
            // before submission. Once started, finish a single window's
            // size/position pair and resolve an uncertain platform reply.
            if firstSubmission == nil { firstSubmission = Clock.now }
            try port.submit(request) {
                try check()
                uncertain = true
                writes += 1
            }
            if history.original[request.window] == nil { history.original[request.window] = request.expected }
            history.sent[request.window] = request
        }
        let sent = Clock.now
        try port.authorized()
        try check()
        var confirm: [ManagedWindow: PlacementRequest] = [:]
        for p in proposal.placements where history.sent[p.window] != nil { confirm[p.window] = p }
        let after = try port.read(required, confirming: confirm, checking: check)
        try port.authorized()
        try check()
        try desk.commit(proposal, observed: after)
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
