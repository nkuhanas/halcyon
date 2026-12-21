import DesktopCore
import OwnerDesktop
import WindowPlanner

// The native writer and the fault fixtures cross exactly this boundary.
// No simulated port can be selected by a live client.
package protocol FramePort: AnyObject {
    func authorized() throws
    func read(_ expected: Set<ManagedWindow>, confirming: [ManagedWindow: PlacementRequest],
              checking: () throws -> Void) throws -> FrameSample
    func submit(_ request: PlacementRequest, checking: () throws -> Void, progress: inout FrameSettlement.Progress?,
                beforeFirstWrite: () throws -> Void) throws
}

package struct Outcome: Sendable {
    package let changed: Int
    package let attention: ManagedWindow?
    package let planNS, dispatchNS, readbackNS: UInt64
    package let firstSubmission: UInt64?
    // Only a verified departure hands its actual post-layout frames to
    // focus reconciliation. Never use the old tree or planned rectangles.
    package let reflow: FrameSample?
}

package final class Transactions {
    package private(set) var desk: OwnerDesk
    package private(set) var writes = 0
    package private(set) var commits = 0
    package private(set) var visibleSplits = 0
    package private(set) var uncertain = false
    package private(set) var dispute: Dispute?
    private var visibilitySettled = false
    private let port: any FramePort

    package init(_ initial: OwnerDesk, _ port: any FramePort) {
        desk = initial
        self.port = port
    }

    // Verified members and unresolved homes are one checkpoint. No later
    // navigation or coalesced disk write can forget the unresolved portion.
    package private(set) var pendingHomes: [UInt32: NativeLedger.Home] = [:]
    package var checkpoint: ((OwnerDesk, FrameSample, [UInt32: NativeLedger.Home]) -> Void)?
    private var lastSample: FrameSample?

    private func publish(_ sample: FrameSample) {
        lastSample = sample
        checkpoint?(desk, sample, pendingHomes)
    }

    package func mayDiscover(_ alias: UInt32) -> Bool {
        pendingHomes[alias] == nil && (lastSample?.frames.count ?? 0) + pendingHomes.count < OwnerDesk.limit
    }

    package func forget(_ home: NativeLedger.Home) {
        guard !uncertain, pendingHomes[home.alias] == home, let lastSample else { return }
        pendingHomes[home.alias] = nil
        publish(lastSample)
    }

    package func depart(_ retired: Set<ManagedWindow>, suspending hidden: Set<ManagedWindow>,
                        observeOnly: Bool = false) throws -> Outcome {
        guard !uncertain, retired.isDisjoint(with: hidden) else { throw TrialError.unverified }
        if hidden.isEmpty { return try apply(.departed(retired), observeOnly: observeOnly) }
        // A suspension retires the handle from the active tree, not its
        // workspace. Retain the last committed observation, never a guess.
        guard let lastSample else { throw WMFailure.incomplete }
        var reservations = pendingHomes
        for row in try NativeLedger.records(desk, frames: lastSample.frames, only: hidden) {
            guard reservations.updateValue(row, forKey: row.alias) == nil else { throw WMFailure.identityChanged }
        }
        var history = Redirect()
        return try perform(.departed(retired.union(hidden)), observeOnly: observeOnly, history: &history,
                           current: { true }, beforeDispatch: {}, reservations: reservations)
    }

    package func resume(_ suspended: SuspendedHome, as id: ManagedWindow, sameHandle: Bool, matched: Rect,
                        observeOnly: Bool = false, current: () -> Bool) throws {
        let edit = try suspended.returning(id, sameHandle: sameHandle)
        guard !uncertain, let alias = UInt32(exactly: id.alias), let row = pendingHomes[alias],
              row.identifies(id), row.slot == suspended.slot, row.floating == suspended.floating
        else { throw WMFailure.identityChanged }
        if Screen.parked(matched, on: desk.screens) {
            // The corner is not a drag. Preserve the last usable float
            // frame and wait for a real reveal before touching geometry.
            try reconnect(id, matched: matched, current: current)
            return
        }
        var reservations = pendingHomes
        reservations[alias] = nil
        var history = Redirect()
        _ = try perform(edit, observeOnly: observeOnly, history: &history, current: { true }, beforeDispatch: {
            guard current() else { throw WMFailure.refused }
        }, reservations: reservations)
    }

    // A delayed match still needs two complete cuts and the current
    // intent fence, including after numbered AX confirmation.
    package func reconnect(_ id: ManagedWindow, matched: Rect, confirmed: ChangedFrame? = nil,
                           current: () -> Bool) throws {
        guard !uncertain, redirect == nil, let alias = UInt32(exactly: id.alias),
              let home = pendingHomes[alias], home.identifies(id) else { throw WMFailure.identityChanged }
        try observeMember(id, matched: matched, current: current) {
            home.resident(id, frame: $0, screens: desk.screens, confirmed: confirmed)
        }
    }

    // Qt may present a unique video surface before it will answer
    // AXFocusedWindow. Bind a verified surface without granting it focus
    // or trying to settle unrelated geometry. Only an explicit workspace
    // action or the separate focus-gated fit path can later move it.
    package func bindVideo(_ id: ManagedWindow, slot: Int, matched: Rect, current: () -> Bool) throws {
        guard !uncertain, redirect == nil, let alias = UInt32(exactly: id.alias),
              mayDiscover(alias), slot == desk.selected,
              desk.layout.trees[Slot.id(slot)]?.members.isEmpty == true,
              !pendingHomes.values.contains(where: {
                  let sameProcess = UInt64($0.pid) == id.process && $0.birth == id.birth
                  return ($0.slot == slot) != sameProcess
              }),
              !Screen.parked(matched, on: desk.screens),
              let screen = desk.screens.first(where: { desk.layout.visible[$0.panel.id] == Slot.id(slot) }),
              matched.intersection(screen.work) > 0 else { throw WMFailure.refused }
        try observeMember(id, matched: matched, current: current) { frame in
            Resident(id, slot: slot, frame: frame, floating: true)
        }
    }

    private func observeMember(_ id: ManagedWindow, matched: Rect, current: () -> Bool,
                               resident: (Rect) -> Resident?) throws {
        func check() throws {
            guard current() else { throw WMFailure.stale }
        }
        var members = desk.members
        guard members.insert(id).inserted else { throw WMFailure.identityChanged }
        try port.authorized()
        try check()
        let first = try port.read(members, confirming: [:], checking: check)
        try check()
        let after = try port.read(members, confirming: [:], checking: check)
        guard let frame = after.frames[id], frame.matches(matched),
              let saved = resident(frame)
        else { throw WMFailure.noReadback }
        var next = desk
        try next.reattach(saved, first, after)
        try port.authorized()
        try check()
        desk = next
        if let alias = UInt32(exactly: id.alias), pendingHomes.removeValue(forKey: alias) != nil {
            recovery.rejoined = (recovery.rejoined ?? 0) + 1
        }
        visibilitySettled = false
        commits += 1
        publish(after)
    }

    package func rejoin(following ledger: NativeLedger? = nil, gaps: [NativeLedger.Gap] = []) throws {
        guard !uncertain, commits == 0 else { throw TrialError.unverified }
        let members = desk.members
        try port.authorized()
        let first = try port.read(members, confirming: [:], checking: port.authorized)
        let after = try port.read(members, confirming: [:], checking: port.authorized)
        try port.authorized()
        let split = ledger?.revealedSplit(in: desk, observed: after)
        try desk.rejoin(first, after, observedSplit: split)
        // Rejoining records lifetimes without repairing interrupted moves.
        // An identical number can still require a first real reveal.
        visibilitySettled = true
        desk.layout.forEachPlacement { item, _ in
            guard let frame = after.frames[item.window] else { visibilitySettled = false; return }
            if Screen.parked(frame, on: desk.screens) == item.visible { visibilitySettled = false }
            // A bound sibling can still be half-sized. Its first explicit
            // selection is allowed to settle layout even on the current slot.
            if item.visible, !item.floating, let pixels = item.frame,
               let panel = desk.screens.first(where: { $0.panel.id == item.display }) {
                let planned = panel.points(pixels)
                if !frame.matches(planned) && !Screen.clippedAtEdge(frame, target: planned, on: desk.screens) {
                    visibilitySettled = false
                }
            }
        }
        if split != nil { recovery.observedSplit = true }
        pendingHomes = ledger?.remaining(after: members) ?? [:]
        if !pendingHomes.isEmpty { recovery.deferred = pendingHomes.count }
        if !gaps.isEmpty { recovery.gaps = gaps }
        commits += 1
        publish(after)
    }

    package struct Recovery: Codable, Equatable, Sendable {
        package fileprivate(set) var resumed = 0
        package fileprivate(set) var restored = 0
        package fileprivate(set) var settledSends: Int?
        package fileprivate(set) var heldSends: Int?
        package fileprivate(set) var constrainedArrivals = 0
        package fileprivate(set) var fittedSplits: Int?
        package fileprivate(set) var keptTiles: Int?
        package fileprivate(set) var observedSplit: Bool?
        package fileprivate(set) var deferred: Int?
        package fileprivate(set) var gaps: [NativeLedger.Gap]?
        package fileprivate(set) var rejoined: Int?
        package fileprivate(set) var streamTiles: Int?
        package fileprivate(set) var streamConstrained: Int?
        package fileprivate(set) var lastIssue: TrialError?
        package init() {}
    }
    package private(set) var recovery = Recovery()

    // Keep the base and the exact lifetime of each submission until commit.
    // Only an absolute navigation can continue a superseded navigation.
    private struct Redirect {
        var original: [ManagedWindow: Rect] = [:]
        var sent: [ManagedWindow: PlacementRequest] = [:]
        // Scoped to the interrupted navigation only. Never persist a
        // temporary move as a home or advertise it as a verified frame.
        var stages: [ManagedWindow: FrameSettlement.Progress] = [:]
        var start: FrameSample?
        var inFlight = false

        func repeating(_ request: PlacementRequest) -> Bool {
            guard let last = sent[request.window] else { return false }
            return last.desired == request.desired && last.visible == request.visible
        }
    }
    private var redirect: Redirect?

    // An explicit repeat is still a new intent. The published rail can
    // lag behind an interrupted layout, so only this state owner may
    // declare an unchanged selection. Never bypass redirect settlement.
    package func repeatsSelection(_ sample: Sample) -> Bool {
        guard let slot = sample.destination, slot == sample.home, visibilitySettled,
              !uncertain, redirect == nil, sample.revision == desk.layout.version.revision,
              desk.layout.selected == Slot.id(slot) else { return false }
        return sample.focus.selected == desk.selection
    }
    private struct NewDestination: Error {}

    @discardableResult
    package func apply(_ change: DesktopEdit, observeOnly: Bool = false,
                       beforeDispatch: () throws -> Void = {}) throws -> Outcome {
        guard !uncertain else { throw TrialError.unverified }
        var history = Redirect()
        return try perform(change, observeOnly: observeOnly, history: &history, current: { true },
                           beforeDispatch: beforeDispatch)
    }

    // A send must finish or settle before a later navigation can use
    // its membership. Never transfer the later key's attention to this edit.
    // On a delayed read, require the same two independent cuts as navigation.
    // A proved no-effect keeps the old home. Neither case repeats a setter.
    package func send(_ intent: OwnerIntent, beforeDispatch: () throws -> Void,
                      continuing: () throws -> Void) throws -> Outcome? {
        guard case .send = intent.command, intent.target != nil, !uncertain else { throw TrialError.refused }
        let change = DesktopEdit.owner(intent)
        var history = Redirect()
        do {
            return try perform(change, observeOnly: false, history: &history, current: { true },
                               beforeDispatch: beforeDispatch)
        } catch let issue as TrialError where uncertain && Self.canSettle(issue) {
            recovery.lastIssue = issue
            do {
                let result = try resolve(change, history: &history, current: { true }, beforeDispatch: continuing)
                if result != nil { recovery.settledSends = (recovery.settledSends ?? 0) + 1 }
                else { recovery.heldSends = (recovery.heldSends ?? 0) + 1 }
                return result
            } catch is WindowTransition { throw TrialError.interruptedLayout }
            catch is PlanError { throw TrialError.unverified }
            catch WMFailure.focusChanged { throw TrialError.unverified }
        }
    }

    // The resident path has independently matched the application birth,
    // window and destination. Corrections are limited to an identified
    // visible pair. Never relax a hidden workspace's placement.
    package func placeArrival(_ id: ManagedWindow, slot: Int, hint: Placement) throws -> Outcome {
        guard !uncertain else { throw TrialError.unverified }
        var history = Redirect()
        let join = DesktopEdit.arrived(id, slot, hint, floating: false)
        do {
            return try perform(join, observeOnly: false, history: &history, current: { true }, beforeDispatch: {})
        } catch let issue as TrialError where uncertain && Self.canSettle(issue) {
            recovery.lastIssue = issue
            if let before = history.start?.frames[id], let sent = history.sent[id] {
                dispute = Dispute(issue: issue, before: before, asked: sent.desired)
            }
            guard let base = history.start,
                  let panel = desk.screens.first(where: { desk.layout.visible[$0.panel.id] == Slot.id(slot) }),
                  desk.layout.trees[Slot.id(slot)]?.mask == nil else { throw issue }
            let initial = try desk.prepare(join, given: base)
            guard let requested = initial.placements.first(where: { $0.window == id }), requested.visible else { throw issue }
            let observed = try stableCut(base, current: { true }, noting: id)
            let tile = try desk.prepare(join, given: observed, beforeRedirection: history.original)
            if tile.writes.isEmpty {
                let result = try perform(join, observeOnly: true, history: &history, current: { true },
                                         beforeDispatch: {}, stable: observed)
                recovery.resumed += 1
                return result
            }

            if issue == .sizeMismatch || issue == .frameMismatch,
               let correction = SiblingFit.resolve(in: desk, slot: slot, panel: panel, arrival: requested,
                                                    before: base, after: observed, sent: history.sent) {
                let edit = correction.edit
                let adjusted = try desk.prepare(edit, given: observed, beforeRedirection: history.original)
                guard correction.permits(adjusted, screens: desk.screens),
                      !adjusted.writes.contains(where: history.repeating) else { throw issue }
                let result = try perform(edit, observeOnly: false, history: &history, current: { true },
                                         beforeDispatch: {}, stable: observed)
                if correction.floating { recovery.constrainedArrivals += 1 }
                else { recovery.fittedSplits = (recovery.fittedSplits ?? 0) + 1 }
                return result
            }

            // A utility can also cap its maximum size. For a smaller frame
            // require the requested origin and a positive, explicit size
            // mismatch. A late reply, an arbitrary move or a window on the
            // wrong panel is never evidence of a maximum. The float gets
            // its own proposal and a separate verification of every frame.
            guard issue == .sizeMismatch || issue == .frameMismatch, history.sent[id] == requested,
                  let actual = observed.frames[id], actual.valid,
                  panel.work.intersection(actual) == actual.width * actual.height else { throw issue }
            let larger = actual.width > requested.desired.width + 1 || actual.height > requested.desired.height + 1
            let capped = issue == .sizeMismatch && actual.width >= 120 && actual.height >= 80
                && FrameSettlement.mismatch(requested, actual: actual, stream: false) == .sizeMismatch
            guard larger || capped else { throw issue }
            for (other, frame) in observed.frames where other != id {
                guard base.frames[other]?.matches(frame) == true ||
                      history.sent[other]?.verified(frame, screens: desk.screens) == true else { throw issue }
            }
            let fallback = DesktopEdit.arrived(id, slot, hint, floating: true)
            let plan = try desk.prepare(fallback, given: observed, beforeRedirection: history.original)
            for move in plan.writes {
                guard move.window != id, history.sent[move.window] != nil, !history.repeating(move),
                      let original = base.frames[move.window],
                      move.verified(original, screens: desk.screens) else { throw issue }
            }
            let result = try perform(fallback, observeOnly: false, history: &history, current: { true },
                                     beforeDispatch: {}, stable: observed)
            recovery.constrainedArrivals += 1
            return result
        }
    }

    // A stream is first bound without moving it. Fit only that lifetime on
    // its own selected workspace. This transaction cannot activate anything,
    // take focus from a neighbor, or repair unrelated drift on the other bank.
    package func tileStream(_ window: ManagedWindow, observed: Rect, holds: inout AdmissionHolds,
                            authorize: () throws -> Void) throws -> Bool {
        let page = desk.layout.selected
        guard !uncertain, redirect == nil, holds.admits(window), desk.selection == window,
              let tree = desk.layout.trees[page], tree.members == [window], tree.isFloating(window.id),
              tree.mask == nil, desk.exposed(window), !Screen.parked(observed, on: desk.screens)
        else { throw TrialError.refused }
        let change = DesktopEdit.owner(OwnerIntent(.float, target: window))
        var history = Redirect()
        defer { if uncertain { holds.hold(window) } }
        do {
            _ = try perform(change, observeOnly: false, history: &history, current: { true },
                            beforeDispatch: authorize, stream: (window, observed))
        } catch {
            // A rejected or late setter can leave the surface partly moved.
            // Settle from independent cuts. Never repeat a setter or unpark
            // another window in response to an indeterminate reply.
            guard uncertain, let base = history.start, let request = history.sent[window] else { throw error }
            let fresh = try stableCut(base, current: { true })
            guard let actual = fresh.frames[window], !Screen.parked(actual, on: desk.screens),
                  fresh.frames.allSatisfy({ $0.key == window || base.frames[$0.key] == $0.value })
            else { throw TrialError.unverified }
            let tiled = request.verified(actual, screens: desk.screens)
            var observation = Redirect()
            _ = try perform(tiled ? change : .noticed(window), observeOnly: true, history: &observation,
                            current: { true }, beforeDispatch: {}, stable: fresh)
            if !tiled {
                holds.hold(window)
                recovery.streamConstrained = (recovery.streamConstrained ?? 0) + 1
                return false
            }
        }
        recovery.streamTiles = (recovery.streamTiles ?? 0) + 1
        return true
    }

    // Only absolute navigation can replace an in-progress navigation.
    // In particular a close, send, launch or tile cannot inherit its effects.
    package func navigate(_ slot: Int, pick window: UInt64? = nil, current: () -> Bool,
                          beforeDispatch: () throws -> Void = {}) throws -> Outcome? {
        guard !uncertain || redirect != nil else { throw TrialError.unverified }
        var history = redirect ?? Redirect()
        redirect = nil
        do {
            let change = DesktopEdit.owner(OwnerIntent(window.map { .window(slot, $0) } ?? .workspace(slot)))
            if !history.inFlight {
                do {
                    return try perform(change, observeOnly: false, history: &history,
                                       current: current, beforeDispatch: beforeDispatch)
                } catch let issue as TrialError where uncertain && Self.canSettle(issue) {
                    history.inFlight = true
                    recovery.lastIssue = issue
                }
            }
            return try resolve(change, history: &history, current: current, beforeDispatch: beforeDispatch)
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

    private static func canSettle(_ issue: TrialError) -> Bool {
        switch issue {
        case .writeTimeout, .sizeMismatch, .originMismatch, .frameMismatch, .parkMismatch, .streamMismatch:
            true
        default: false
        }
    }

    // No speculative retry. Establish two matching cuts on exactly the
    // same window lifetimes. A new selection can interrupt either read.
    private func stableCut(_ base: FrameSample, current: () -> Bool, noting arrival: ManagedWindow? = nil) throws -> FrameSample {
        func check() throws {
            guard current() else { throw NewDestination() }
        }
        let ids = Set(base.frames.keys)
        func read() throws -> FrameSample {
            try port.authorized()
            try check()
            let sample = try port.read(ids, confirming: [:], checking: check)
            if let arrival, let frame = sample.frames[arrival] { dispute?.seen.append(frame) }
            guard Set(sample.frames.keys) == ids else { throw TrialError.inventory }
            return sample
        }
        let a = try read()
        let b = try read()
        try check()
        guard base.sequence < a.sequence, a.sequence < b.sequence, base.tick <= a.tick, a.tick <= b.tick,
              a.frames == b.frames else { throw TrialError.unverified }
        return b
    }

    // A timed-out AX setter may have taken effect. If it did, finish only
    // the still-unsent work. If it did not, the old selection may be kept
    // only after verifying or reversing our own acknowledged moves. Never
    // repair unrelated drift or change a window whose identity was lost.
    private func resolve(_ change: DesktopEdit, history: inout Redirect, current: () -> Bool,
                         beforeDispatch: () throws -> Void) throws -> Outcome? {
        guard let base = history.start else { throw TrialError.unverified }
        let observed = try stableCut(base, current: current)
        for (id, frame) in observed.frames {
            if base.frames[id]?.matches(frame) == true { continue }
            guard let last = history.sent[id],
                  last.verified(frame, screens: desk.screens) || last.expected.matches(frame) ||
                  FrameSettlement.intermediate(last, observed: frame, screens: desk.screens,
                                               progress: history.stages[id])
            else { throw TrialError.changedFrame }
        }
        let desired = try desk.prepare(change, given: observed, beforeRedirection: history.original)
        // A repeat during a staged crossing may still have an unsent
        // shrink or final move. Require the exact intermediate frame on
        // both reads. A submitted final position has no continuation.
        var remaining = [ManagedWindow: FrameSettlement.Progress]()
        for request in desired.writes where history.repeating(request) {
            if let progress = history.stages[request.window],
               progress.matches(request.expected, for: request, screens: desk.screens) {
                remaining[request.window] = progress
            }
        }
        let restore = desired.writes.contains { history.repeating($0) && remaining[$0.window] == nil }
        let next = restore ? .owner(OwnerIntent(.workspace(desk.selected))) : change
        if restore {
            let prior = try desk.prepare(next, given: observed, beforeRedirection: history.original)
            for request in prior.writes {
                guard let priorWrite = history.sent[request.window], !history.repeating(request),
                      let original = base.frames[request.window],
                      request.verified(original, screens: desk.screens)
                        || canRepark(request, after: priorWrite, original: original)
                else { throw TrialError.unverified }
            }
        }
        history.inFlight = false
        let result = try perform(next, observeOnly: false, history: &history, current: current,
                                 beforeDispatch: beforeDispatch, stable: observed,
                                 remaining: restore ? [:] : remaining)
        if restore {
            recovery.restored += 1
            return nil
        }
        recovery.resumed += 1
        return result
    }

    // A sibling that reached its verified tile can have a different
    // width than it had while parked. Re-hide the new size at the same
    // display edge, without undoing the resize or replaying the failure.
    private func canRepark(_ request: PlacementRequest, after sent: PlacementRequest, original: Rect) -> Bool {
        let screens = desk.screens
        guard !request.visible, sent.visible, sent.expected == original,
              sent.verified(request.expected, screens: screens),
              request.desired.width == request.expected.width,
              request.desired.height == request.expected.height,
              Screen.parked(original, on: screens), Screen.parked(request.desired, on: screens),
              let bounds = screens.first(where: { original.intersection($0.bounds) > 0 })?.bounds,
              request.desired.intersection(bounds) > 0 else { return false }
        return (original.x < bounds.x) == (request.desired.x < bounds.x)
    }

    // Focus discovery has no geometry effects. Yield its census immediately
    // when the owner has selected a destination.
    package func notice(_ item: ManagedWindow, current: () -> Bool) throws -> Bool {
        guard !uncertain else { throw TrialError.unverified }
        var history = Redirect()
        do {
            _ = try perform(.noticed(item), observeOnly: true, history: &history,
                            current: current, beforeDispatch: {})
            return true
        } catch is NewDestination { return false }
        catch WMFailure.noReadback where !uncertain {
            // A native resize may span both focus observations. No write
            // was possible, so leave the prior observation intact.
            return false
        }
    }

    private func perform(_ change: DesktopEdit, observeOnly: Bool, history: inout Redirect,
                         current: () -> Bool, beforeDispatch: () throws -> Void,
                         stable: FrameSample? = nil,
                         remaining: [ManagedWindow: FrameSettlement.Progress] = [:],
                         stream: (window: ManagedWindow, frame: Rect)? = nil,
                         reservations: [UInt32: NativeLedger.Home]? = nil) throws -> Outcome {
        func check() throws {
            guard current() else { throw NewDestination() }
        }
        try port.authorized()
        try check()
        var required = desk.members
        if case .arrived(let w, _, _, _, _) = change {
            let held = reservations ?? pendingHomes
            guard let alias = UInt32(exactly: w.alias), held[alias] == nil,
                  required.count + held.count < OwnerDesk.limit else { throw WMFailure.refused }
            required.insert(w)
        }
        if case .departed(let lost) = change { required.subtract(lost) }
        let before = try stable ?? port.read(required, confirming: [:], checking: check)
        if history.start == nil { history.start = before }
        try check()
        let start = Clock.now
        var proposal = try desk.prepare(change, given: before, beforeRedirection: history.original)
        // A fresh AX + WindowServer cut is the only source of current
        // positions. Do not send an already issued, identical effect twice.
        let work = proposal.writes.filter { remaining[$0.window] != nil || !history.repeating($0) }
        if observeOnly && !work.isEmpty { throw WMFailure.refused }
        if let stream {
            guard before.frames[stream.window] == stream.frame,
                  work.allSatisfy({ $0.window == stream.window && $0.visible })
            else { throw WMFailure.drift }
        }
        let planned = Clock.now
        try check()
        // AX validation can block between planning and the first setter.
        // Authorize a window transfer at the last possible moment, once.
        let checkAtWrite: Bool
        if case .owner(let edit) = change, case .send = edit.command, !work.isEmpty, history.sent.isEmpty {
            checkAtWrite = true
        } else {
            checkAtWrite = false
            try beforeDispatch()
        }
        try port.authorized()
        var firstSubmission: UInt64?
        for request in work {
            try port.authorized()
            try check()
            // Recheck after AX validation and before each setter. A
            // superseded half-move needs independent settlement.
            if firstSubmission == nil { firstSubmission = Clock.now }
            var progress = remaining[request.window]
            var began = false
            defer { if began { history.stages[request.window] = progress } }
            try port.submit(request, checking: {
                try check()
                if stream != nil { try beforeDispatch() }
            }, progress: &progress) {
                try check()
                if checkAtWrite && history.sent.isEmpty { try beforeDispatch() }
                uncertain = true
                writes += 1
                history.inFlight = true
                if history.original[request.window] == nil { history.original[request.window] = request.expected }
                history.sent[request.window] = request
                began = true
            }
            history.inFlight = false
        }
        let sent = Clock.now
        try port.authorized()
        try check()
        var confirm: [ManagedWindow: PlacementRequest] = [:]
        for p in proposal.placements where history.sent[p.window] != nil { confirm[p.window] = p }
        let after: FrameSample
        do {
            after = try port.read(required, confirming: confirm, checking: check)
        } catch let issue as TrialError where issue == .sizeMismatch || issue == .frameMismatch {
            // Accept a tile that holds its own shape only when nothing is left to move.
            guard stream == nil, let seen = try? stableCut(before, current: current), desk.keep(proposal, seen)
            else { throw issue }
            proposal = try desk.prepare(change, given: seen, beforeRedirection: history.original)
            guard proposal.writes.isEmpty else { throw issue }
            after = try port.read(required, confirming: [:], checking: check)
            recovery.lastIssue = issue
            recovery.keptTiles = (recovery.keptTiles ?? 0) + 1
        }
        try port.authorized()
        try check()
        try desk.commit(proposal, observed: after)
        visibilitySettled = true
        if case .arrived(let new, let slot, _, false, _) = change,
           desk.exposed(new), let tree = desk.layout.trees[Slot.id(slot)],
           tree.mask == nil, tree.leaves.count >= 2, tree.bounds[new.id] != nil {
            visibleSplits += 1
        }
        commits += 1
        uncertain = false
        if let reservations { pendingHomes = reservations }
        publish(after)
        let reflow: FrameSample? = if case .departed = change { after } else { nil }
        return Outcome(changed: work.count, attention: proposal.attention, planNS: planned - start,
                       dispatchNS: sent - planned, readbackNS: Clock.now - sent,
                       firstSubmission: firstSubmission, reflow: reflow)
    }
}
