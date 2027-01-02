import AppKit
import DesktopProfile
import DesktopCore
import OwnerDesktop
import WindowPlanner

// A pressed button fences adoption of another window. It does not
// invalidate evidence for an outline already on the focused window.
package enum FocusRead: Equatable {
    case skip, inspect, reconcile

    package init(shielded: Bool, pressed: Bool, panels: [UInt32]?) {
        if !pressed && !shielded { self = .reconcile }
        else if let panels, !pressed || !panels.isEmpty { self = .inspect }
        else { self = .skip }
    }
}

struct Census: Sendable {
    let update: Feedback?
    let followup: UInt64?
    let ready, launchReady: Bool
    let outline: OutlineObservation?
}

extension Executor {
    func observe(sequence: UInt64, pointer: PointerSample?, panels: [UInt32]?) async throws -> Census {
        recheckAt = nil
        var outline: OutlineObservation?
        var update = try reconcile(sequence: sequence, pointer: pointer, panels: panels, outline: &outline)
        if closeFocus != nil, let restored = try await keepCursorFocus(sequence) {
            update = restored
            outline = nil
        }
        requestCut(closes.next(after: Clock.now))
        guard ForegroundGuard.current == .local else {
            // A stream may defer a pending removal. Never release the
            // same blocked navigation on an unexamined cut.
            let ready = departures.pending.isEmpty
            return Census(update: update, followup: recheckAt, ready: ready, launchReady: true, outline: nil)
        }
        let now = Clock.now
        if arrival != nil { requestCut(launchProbe.next(after: now)) }
        if let port, let transactions {
            try maintainFloatOrder(port, transactions, sequence: sequence)
        }
        // Leave the split path clear for its next observation.
        if recheckAt == nil { port?.registerSignals() }
        let closePending = transactions.map { closes.affects($0.desk.selected) } ?? false
        return Census(update: update, followup: recheckAt, ready: departures.pending.isEmpty,
                      launchReady: !closePending && launching == nil && arrival == nil, outline: outline)
    }

    func requestCut(_ at: UInt64?) {
        if let at { recheckAt = min(at, recheckAt ?? at) }
    }

    // A single census, shared across applications. A disappearance must
    // survive two cuts. A missing or reused lifetime never authorizes a
    // write to a replacement instance.
    private func reconcile(sequence: UInt64, pointer: PointerSample?, panels: [UInt32]?,
                           outline: inout OutlineObservation?) throws -> Feedback? {
        let (frames, tx) = try primary()
        let stream = ForegroundGuard.current == .stream
        if stream && !fences.inbox.awaitingNavigation(sequence) {
            _ = retireEndedLaunch()
            if !replacedStream(frames, tx) {
                departures.pause()
                outline = streamOutline(frames, tx, panels: panels)
                return try observeStream(frames, tx, sequence)
            }
        }
        streamFit.reset()
        let server = try ServerCut()
        if !stream {
            let revision = fences.inventoryEpoch.load(ordering: .acquiring)
            freshWindows.observe(server.rows.mapValues(\.pid), desk: tx.desk, at: Clock.now,
                                 generation: revision) { alias, pid in
                guard pid != getpid(), server.rows[alias]?.layer == 0, tx.mayDiscover(alias),
                      !known.contains(alias), frames.suspended[alias] == nil else { return nil }
                return (try? Lifetime(pid))?.birth
            }
        }
        let evidence = frames.losses(server, pending: departures.pending)
        switch try departures.inspect(evidence, now: Clock.now) {
        case .stable: break
        case .wait(let until):
            requestCut(until)
            return nil
        case .retire(let lost, let since):
            note(departed: lost, hidden: [], server)
            return try detach(lost, pausing: [], since: since, frames, tx, observingStream: stream,
                              sequence: sequence, pointer: pointer)
        case .suspend(let hidden, let lost, let since):
            note(departed: lost, hidden: hidden, server)
            return try detach(lost, pausing: hidden, since: since, frames, tx, observingStream: stream,
                              sequence: sequence, pointer: pointer)
        }
        if stream { return nil }
        reconcileLayers(server, frames, tx, sequence: sequence)
        if !frames.suspended.isEmpty, let feedback = try revisit(server, frames, tx, sequence: sequence) {
            return feedback
        }
        if retireEndedLaunch() { return Feedback(tx, "No matching window") }
        if !tx.pendingHomes.isEmpty, launching == nil, arrival == nil, closeFocus == nil,
           let update = try recoverHomes(server, frames, tx, sequence: sequence) { return update }
        if let update = try discover(server, frames, tx, sequence, pointer) { return update }
        let focus = FocusRead(shielded: Clock.now < focusShieldUntil,
                              pressed: NSEvent.pressedMouseButtons != 0, panels: panels)
        guard sequence == intent, focus != .skip else { return nil }
        if let item = front(frames) {
            // A click or an explicit key can protect logical selection
            // while the independent, passive outline read still runs.
            defer {
                if let panels, !closes.contains(item.id), sequence == intent {
                    outline = OutlineObservation(item, tx, server, panels: panels)
                }
            }
            guard focus == .reconcile, NSEvent.pressedMouseButtons == 0 else { return nil }
            if !tx.desk.exposed(item.id) {
                // Do not select a window just because an app retained focus
                // after its slot was parked. Never infer a new home.
                guard LandingState.parkedFocus(try? item.read(server), on: tx.desk.screens),
                      item.ownsFocus(), sequence == intent, NSEvent.pressedMouseButtons == 0 else { return nil }
                return Feedback(tx, "Parked focus", land: true)
            }
            if item.isStream { return nil }
            if tx.desk.selection != item.id {
                // The transient app fallback is not an owner choice. Do
                // not advance the revision under the pending reflow hit.
                guard closeFocus == nil, !closes.affects(tx.desk.selected) else { return nil }
                guard CursorFocus.accepts(item.id, in: tx.desk, pointer: pointer, enabled: pointerOwnsFocus)
                else { return nil }
                guard try tx.notice(item.id, current: { sequence == intent }) else { return nil }
                return Feedback(tx, "Workspace \(tx.desk.selected)")
            }
        }
        return nil
    }

    /// True when the launch ran out of time. Also runs under a stream, which waits for an open launch.
    private func retireEndedLaunch() -> Bool {
        if let ticket = arrival, let pid = pid_t(exactly: ticket.process) {
            let process = try? Lifetime(pid)
            let ended = process.map { $0.birth != ticket.birth } ?? (NSRunningApplication(processIdentifier: pid) == nil)
            // A closed receiver cannot acquire a later window. Leave
            // its launch unverified and free the slot for new work.
            if ended { retireLaunch() }
        }
        guard let expiry = launching?.expires ?? arrival?.origin.expires, Clock.now >= expiry else { return false }
        retireLaunch()
        return true
    }

    /// A window the WM stops managing while the WindowServer still shows it is lost to the owner:
    /// its number is not rematched until it leaves the screen and returns. Trace every departure and count those.
    private func note(departed lost: Set<ManagedWindow>, hidden: Set<ManagedWindow>, _ server: ServerCut) {
        let at = Int64(Date().timeIntervalSince1970 * 1000)
        for w in lost { UInt32(exactly: w.alias).map { retiredWindows.retire($0) } }
        for w in lost.union(hidden).sorted(by: { $0.alias < $1.alias }) {
            let live = UInt32(exactly: w.alias).flatMap { server.rows[$0] }.map { $0.onScreen && $0.pid == pid_t(w.process) } ?? false
            departed.append(DepartureTrace(at: at, window: w.alias, pid: w.process, hidden: hidden.contains(w), onScreen: live))
            if live && !hidden.contains(w) { releasedLive += 1 }
        }
        if departed.count > 16 { departed.removeFirst(departed.count - 16) }
        trace.departed = departed
        traces?.submit(trace)
    }

    private func detach(_ lost: Set<ManagedWindow>, pausing: Set<ManagedWindow>, since: UInt64,
                        _ frames: NativeFrames, _ tx: Transactions, observingStream: Bool,
                        sequence: UInt64, pointer: PointerSample?) throws -> Feedback? {
        let all = lost.union(pausing)
        let hold = try pausing.map { id -> SuspendedWindow in
            guard let handle = frames.windows[id] else { throw WMFailure.identityChanged }
            return SuspendedWindow(home: try SuspendedHome(id, in: tx.desk), handle: handle)
        }
        let oldSelection = tx.desk.selection
        let closedSelection = oldSelection.map { all.contains($0) && !closes.superseded($0, by: sequence) } ?? false
        let removal: Outcome
        do {
            removal = try tx.depart(lost, suspending: pausing, observeOnly: observingStream)
        } catch WMFailure.refused where observingStream && !tx.uncertain {
            // Reflow would move another window. No geometry work while
            // the remote app owns foreground input. Do not spin.
            departures.pause()
            return nil
        }
        if !lost.isEmpty {
            tiling.removed(missing: since, verified: Clock.now, count: lost.count, changed: removal.changed > 0)
        }
        for id in all { frames.retire(id) }
        for entry in hold { frames.suspended[entry.handle.number] = entry }
        for id in all { closes.departed(id, hidden: pausing.contains(id)) }
        departures = Departures()
        if observingStream { requestCut(Clock.now) }
        let removedFront = all.contains { Int32($0.process) == foreground || $0 == oldSelection }
        let pinned = pointerOwnsFocus && tx.desk.screens.count > 1
        let local = !pinned || CursorFocus.ownsSelection(pointer, in: tx.desk)
        closeFocus = nil
        if pointerOwnsFocus, closedSelection, !observingStream, sequence == intent {
            closeFocus = CloseFocus(after: tx.desk, reflow: removal.reflow, pointer: pointer,
                                    sequence: sequence, now: Clock.now)
        }
        return Feedback(tx, "Layout updated", land: tx.desk.selection == nil && removedFront && local,
                        landingDisplay: pinned ? pointer?.display : nil)
    }

    private func deferCandidate(_ row: ServerCut.Row, epoch: UInt64) {
        if deferredCandidates.count < OwnerDesk.limit {
            deferredCandidates[row.alias] = DeferredWindow(pid: row.pid, activation: epoch,
                                                            focus: port?.activation(of: row.pid) ?? 0)
        } else {
            known.insert(row.alias)
        }
        pendingCandidates[row.alias] = nil
    }

    private func discover(_ server: ServerCut, _ frames: NativeFrames, _ tx: Transactions,
                          _ sequence: UInt64, _ pointer: PointerSample?) throws -> Feedback? {
        // A long-lived session prunes retired CG numbers. A live alias
        // is never rematched by geometry or transferred to a new owner.
        known = known.intersection(server.rows.keys)
        for alias in retiredWindows.reopened(visible: { server.rows[$0]?.onScreen })
            where frames.suspended[alias] == nil && !frames.windows.values.contains(where: { $0.number == alias }) {
            known.remove(alias)
            pendingCandidates[alias] = nil
            deferredCandidates[alias] = nil
        }
        if admissions.count > 0 {
            admissions.reconcile(now: Clock.now) { server.rows[$0].map { ($0.pid, $0.frame) } }
            requestCut(admissions.next)
        }
        guard known.count < 65_536 else { throw WMFailure.capacity }
        let active = foreground, epoch = activation
        // The focus can still belong to the first window when its sibling
        // appears. Retry a missed join once the app actually returns. This
        // does no AX work on dormant candidates or on a repeated idle cut.
        deferredCandidates = deferredCandidates.filter {
            $0.value.remains(owner: server.rows[$0.key]?.pid, active: active, activation: epoch,
                             focus: frames.activation)
        }
        // An app can reopen a window where it was parked when the app quit. Saved homes are
        // kept apart by mayDiscover, so the corner alone is no reason to skip a window.
        let appeared = server.order.filter { row in
            row.pid != getpid() && row.manageable && !known.contains(row.alias)
                && tx.mayDiscover(row.alias) && deferredCandidates[row.alias] == nil && !admissions.resting(row.alias)
                && row.frame.width >= 120 && row.frame.height >= 80
        }
        let now = Clock.now
        pendingCandidates = pendingCandidates.filter { server.rows[$0.key]?.pid == $0.value.pid }
        guard appeared.count <= 64, pendingCandidates.count <= 128 else { throw WMFailure.capacity }
        for item in appeared where pendingCandidates[item.alias] == nil
            || (pendingCandidates[item.alias]?.sibling == nil && active == item.pid) {
            let first = pendingCandidates[item.alias]?.first ?? now
            let sibling = tx.desk.selection.flatMap { frames.windows[$0] }.flatMap { server.rows[$0.number] }
            let origin = SiblingOrigin(desk: tx.desk, foreground: active.flatMap(UInt64.init(exactly:)),
                                       process: UInt64(item.pid), alias: UInt64(item.alias),
                                       frame: item.frame, sibling: sibling?.frame)
            var newFloat = pendingCandidates[item.alias]?.newFloat
            if item.workspaceFloat, pendingCandidates[item.alias] == nil, let life = try? Lifetime(item.pid) {
                newFloat = WorkspaceFloatOrigin(bounds: item.frame, birth: life.birth, desk: tx.desk)
            }
            pendingCandidates[item.alias] = PendingCandidate(first: first, pid: item.pid, sibling: origin,
                                                             newFloat: newFloat)
        }
        guard launching == nil else { return nil }
        let eligible = appeared.filter { row in
            guard let pending = pendingCandidates[row.alias] else { return false }
            let first = pending.first
            if now - first >= 6 * Clock.second {
                deferCandidate(row, epoch: epoch)
                return false
            }
            if let ticket = arrival, UInt64(row.pid) == ticket.process { return true }
            let newborn = freshWindows.origin(row.alias, pid: row.pid)
            if let newborn { requestCut(newborn.next(after: now)) }
            if row.pid != active && newborn == nil && pending.sibling == nil &&
                !(row.workspaceFloat && pending.newFloat != nil) {
                return now - first >= 150 * Clock.ms &&
                    ProfileSnapshot.installed?.profile.home(for:
                        NSRunningApplication(processIdentifier: row.pid)?.bundleIdentifier) != nil
            }
            // Unticketed windows retain the stability interval. Schedule
            // the second cut directly instead of waiting for an idle poll.
            guard now >= first + 70 * Clock.ms else {
                requestCut(first + 70 * Clock.ms)
                return false
            }
            return true
        }
        guard !eligible.isEmpty else {
            explainUnmanaged(server, frames, sequence: sequence)
            return nil
        }
        if let ticket = arrival, let first = eligible.first(where: {
            UInt64($0.pid) == ticket.process && !ticket.previous.contains(UInt64($0.alias))
        }), let seen = pendingCandidates[first.alias]?.first {
            launchProbe.candidate(at: seen)
            launches.awaiting = .accessibleWindow
        }
        guard sequence == intent else { return nil }
        // Share the initial AX inventory per process. Slow apps yield
        // between calls to owner input and to the other pending processes.
        let until = Clock.now + 130 * Clock.ms
        let retained = Array(frames.windows.values)
        var additions: [NativeWindow] = []
        let processes = DiscoveryOrder.processes(Set(eligible.map(\.pid)), after: lastDiscovery,
                                                  ticket: arrival.flatMap { pid_t(exactly: $0.process) })
        func check() throws {
            guard sequence == intent, Clock.now < until else { throw WMFailure.stale }
        }
        for pid in processes {
            guard sequence == intent, Clock.now < until else { break }
            lastDiscovery = pid
            guard let application = NSRunningApplication(processIdentifier: pid),
                  WindowOwner.accepts(application), !application.isHidden,
                  let life = try? Lifetime(pid) else { continue }
            guard let list = try? NativeWindow.inventory(life, checking: check) else {
                discovery.readMisses += 1
                continue
            }
            for row in eligible where row.pid == pid {
                guard sequence == intent, Clock.now < until else { break }
                generation += 1
                do {
                    let item = try NativeWindow.discover(row, server, topology.session, generation: generation,
                                                         life: life, list: list, retained: retained,
                                                         fresh: freshWindows.origin(row.alias, pid: pid), checking: check)
                    guard admissions.admits(item.id) else {
                        // A hold follows the exact lifetime across reconnects.
                        deferCandidate(row, epoch: epoch)
                        continue
                    }
                    // A helper can draw its menus as windows too, and a menu must not take a tile.
                    guard application.activationPolicy == .regular || item.isMain else { continue }
                    additions.append(item)
                } catch WMFailure.ambiguous { discovery.ambiguousReads += 1 }
                catch WMFailure.unsupported { continue }
                catch { discovery.readMisses += 1 }
            }
        }
        guard sequence == intent else { return nil }
        if Clock.now >= until {
            discovery.budgetYields += 1
            // Never claim that a launch matched a unique window from a
            // partial batch. A later cut can establish attribution.
            if arrival != nil { return nil }
        }

        if let ticket = arrival {
            do {
                // An AX enumeration can straddle the lease deadline. A late
                // read expires this ticket without ending the whole session.
                let enumerated = Clock.now
                guard enumerated < ticket.origin.expires else {
                    retireLaunch()
                    return Feedback(tx, "No matching window")
                }
                if let id = try ticket.unique(additions.map(\.id), tick: enumerated),
                   let item = additions.first(where: { $0.id == id }) {
                    // The process has already been matched to our launch
                    // completion and the window was absent before dispatch.
                    // Require a second coherent AX + CG view of the same
                    // handle, even on the no-delay path. No replay on drift.
                    launches.awaiting = .stableFrame
                    guard let confirmed = try? item.read(ServerCut(single: item.number)),
                          confirmed.matches(item.initial) else { return nil }
                    let matched = Clock.now
                    guard matched < ticket.origin.expires else {
                        retireLaunch()
                        return Feedback(tx, "No matching window")
                    }
                    let (hint, attention) = try ticket.origin.resolve(on: tx.desk, tick: Clock.now, intent: intent,
                                                                      activation: activation)
                    let origin = ticket.origin.home, active = foreground
                    let prior = tx.visibleSplits
                    let seen = pendingCandidates[item.number]?.first
                    launches.awaiting = .placement
                    let adopted = try adopt(item, in: origin, nextTo: hint, frames, tx)
                    retireLaunch()
                    guard let placement = adopted else {
                        return Feedback(tx, "Reserved for stream")
                    }
                    if tx.visibleSplits > prior, let seen {
                        tiling.split(firstSeen: seen, matched: matched, submitted: placement.firstSubmission,
                                     plan: placement.planNS, verified: Clock.now)
                    }
                    launches.placed += 1
                    let exposed = tx.desk.exposed(id)
                    if exposed && item.ownsFocus() {
                        // The app activated itself. Record the observation
                        // without issuing a second foreground request.
                        if tx.desk.selection != id { _ = try tx.notice(id, current: { sequence == intent }) }
                    } else if attention && exposed, activation == ticket.origin.activation,
                              try focus(item, in: frames, sequence: sequence, before: active) {
                        _ = try tx.notice(id, current: { sequence == intent })
                    }
                    return Feedback(tx, "Placed on \(origin)", land: !exposed && item.ownsFocus())
                }
            } catch WMFailure.ambiguous {
                // Ambiguous attribution cancels the launch ticket. It must
                // not blacklist independently identifiable new windows.
                retireLaunch()
                requestCut(Clock.now)
                return Feedback(tx, "Launch ambiguous")
            }
        }

        guard sequence == intent, !additions.isEmpty else { return nil }
        let visibleFloats = additions.compactMap { item -> (ManagedWindow, Int)? in
            guard let hint = pendingCandidates[item.number]?.newFloat,
                  server.rows[item.number]?.workspaceFloat == true, item.workspaceClient,
                  ProfileSnapshot.installed?.profile.floats(item.bundle) == true,
                  let slot = hint.destination(item.initial, birth: item.life.birth, desk: tx.desk)
            else { return nil }
            return (item.id, slot)
        }
        let siblings = additions.compactMap { item -> (ManagedWindow, SiblingOrigin)? in
            guard let hint = pendingCandidates[item.number]?.sibling,
                  hint.accepts(item.id, frame: item.initial, on: tx.desk) else { return nil }
            return (item.id, hint)
        }
        let choices = additions.compactMap { item -> ArrivalChoice? in
            let focused = item.ownsFocus()
            let free = arrival == nil
            let float = (focused || (free && visibleFloats.count == 1))
                ? visibleFloats.first(where: { $0.0 == item.id })?.1 : nil
            let sibling = (focused || (free && siblings.count == 1))
                ? siblings.first(where: { $0.0 == item.id })?.1 : nil
            let origin = !item.isStream && server.rows[item.number]?.layer == 0
                ? freshWindows.origin(item.number, pid: item.life.pid) : nil
            let routed = ProfileSnapshot.installed?.profile.home(for: item.bundle)
            return ArrivalChoice(window: item.id, focused: focused, home: routed, utility: float, sibling: sibling,
                                 origin: origin, desk: tx.desk, pointer: pointer, now: Clock.now)
        }
        guard let choice = choices.min(by: { $0.precedes($1) }),
              let item = additions.first(where: { $0.id == choice.window }), sequence == intent else { return nil }
        // Independently catch a vanished, animating or recycled surface
        // before making room for it. A failed read leaves the probe alive.
        guard let verified = try? item.read(ServerCut(single: item.number)),
              verified.matches(item.initial), sequence == intent else { return nil }
        let destination = choice.slot
        let seen = pendingCandidates[item.number]?.first
        guard try adopt(item, in: destination, nextTo: choice.hint, frames, tx) != nil else {
            return Feedback(tx, "Reserved for stream")
        }
        discovery.committed(first: seen, verified: Clock.now, background: choice.background,
                            numbered: item.numberMatched)
        if choices.count > 1 { requestCut(Clock.now) }
        if tx.desk.exposed(item.id), item.ownsFocus(),
           CursorFocus.accepts(item.id, in: tx.desk, pointer: pointer, enabled: pointerOwnsFocus) {
            _ = try tx.notice(item.id, current: { sequence == intent })
        }
        return Feedback(tx, "Placed on \(destination)", land: !tx.desk.exposed(item.id) && item.ownsFocus())
    }

    private func adopt(_ item: NativeWindow, in slot: Int, nextTo hint: Placement, _ frames: NativeFrames,
                       _ tx: Transactions) throws -> Outcome? {
        // A stream is a single-window workspace. Withhold the conflicting
        // join without moving it, replaying it, or tearing down the session.
        if item.isStream || frames.hasStream(in: slot, desk: tx.desk) {
            known.insert(item.number)
            pendingCandidates[item.number] = nil
            return nil
        }
        try frames.admit(item)
        let outcome: Outcome
        do {
            let floating = ProfileSnapshot.installed?.profile.floats(item.bundle) == true
            // Focus can discover a regular app with the same size limits
            // as a launched one. Both use the same settlement and never
            // repeat a rejected resize on the incoming window.
            outcome = try tx.discovered(item.id, slot: slot, hint: hint, floating: floating, holds: &admissions)
        } catch is WindowTransition {
            // The new handle was never committed. Leave the original
            // launch ticket in place. This never resubmits the launch.
            guard !tx.uncertain else { throw TrialError.interruptedLayout }
            frames.retire(item.id)
            throw WindowTransition()
        } catch {
            if !tx.uncertain && tx.desk.home(item.id) == nil { frames.retire(item.id) }
            throw error
        }
        known.insert(item.number)
        freshWindows.remove(item.number)
        pendingCandidates[item.number] = nil
        return outcome
    }
}
