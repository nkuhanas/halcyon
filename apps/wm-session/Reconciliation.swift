import AppKit
import DesktopCore
import OwnerDesktop
import WindowPlanner

extension Executor {
    func barAnchors() throws -> [UInt64: BarAnchor] {
        try check()
        return BarAnchor.locate(topology, try ServerCut())
    }

    func observe(sequence: UInt64, pointer: PointerSample?, follow: Bool) throws -> (Feedback?, UInt64?) {
        recheckAt = nil
        let update = try reconcile(sequence: sequence, pointer: pointer, follow: follow)
        guard ForegroundGuard.current == .local else { return (update, nil) }
        let now = Clock.now
        if arrival != nil { requestCut(launchProbe.next(after: now)) }
        if closingWindow != nil {
            if let next = closeProbe.next(after: now) { requestCut(next) }
            else { closingWindow = nil }
        }
        // Leave the split path clear for its next observation.
        if recheckAt == nil { port?.registerSignals() }
        return (update, recheckAt)
    }

    private func requestCut(_ at: UInt64?) {
        if let at { recheckAt = min(at, recheckAt ?? at) }
    }

    // A single census, shared across applications. A disappearance must
    // survive two cuts. A missing or reused lifetime never authorizes a
    // write to a replacement instance.
    private func reconcile(sequence: UInt64, pointer: PointerSample?, follow: Bool) throws -> Feedback? {
        let (frames, tx) = try primary()
        // Karabiner owns the keyboard side. While a stream is frontmost,
        // leave discovery, hover and pending launch attention idle. A local
        // workspace request uses the normal authority and readback path.
        guard ForegroundGuard.current != .stream else { return nil }
        let server = try ServerCut()
        var lost = Set<ManagedWindow>()
        for (id, item) in frames.windows {
            guard let row = server.rows[item.number] else { lost.insert(id); continue }
            guard row.pid == item.life.pid, item.life.current else { throw WMFailure.identityChanged }
            if !row.onScreen { lost.insert(id) }
        }
        if lost.isEmpty { missingSince = nil }
        else if lost != missing { missingSince = Clock.now }
        defer { missing = lost }
        if !lost.isEmpty {
            guard lost.isSubset(of: missing) else {
                if lost.allSatisfy({ server.rows[UInt32($0.alias)] == nil }) {
                    requestCut(Clock.now + 10 * Clock.ms)
                }
                return nil
            }
            guard lost.count == 1, let id = lost.first else { throw TrialError.inventory }
            // An offscreen row with a live handle can be a minimized window,
            // another Space or a transient app state. Return control instead
            // of declaring it dead or unminimizing it.
            if server.rows[UInt32(id.alias)] != nil {
                // A fast probe may catch a closing animation. Never write
                // to an offscreen row or mistake minimization for closure.
                guard let missingSince, Clock.now < missingSince + 650 * Clock.ms else { throw TrialError.inventory }
                requestCut(Clock.now + 45 * Clock.ms)
                return nil
            }
            let removal = try tx.apply(.gone(id))
            if let missingSince, removal.changed > 0 { tiling.removed(missing: missingSince, verified: Clock.now) }
            frames.retire(id)
            if id == closingWindow { closingWindow = nil; closeProbe.clear() }
            return Feedback(tx, "Layout updated", land: tx.desk.selection == nil && foreground == Int32(id.process))
        }
        if let expiry = launching?.expires ?? arrival?.origin.expires, Clock.now >= expiry {
            launching = nil
            arrival = nil
            return Feedback(tx, "No matching window")
        }
        if let update = try discover(server, frames, tx, sequence, pointer) { return update }
        guard sequence == intent, Clock.now >= focusShieldUntil else { return nil }
        if let item = front(frames) {
            if !tx.desk.exposed(item.id) {
                // Do not select a window just because an app retained focus
                // after its slot was parked. Never infer a new home.
                return Feedback(tx, "Parked focus", land: true)
            }
            if item.isStream { return nil }
            if tx.desk.selection != item.id {
                try tx.apply(.noticed(item.id))
                return Feedback(tx, "Workspace \(tx.desk.selected)")
            }
        }
        guard follow, let pointer, let panel = topology.screens.first(where: { $0.panel.id == pointer.display }),
              Clock.now >= pointer.at, Clock.now - pointer.at < 350 * Clock.ms,
              foreground != getpid(), front(frames)?.isStream != true else { return nil }
        let point = Rect(pointer.x / panel.panel.scale, pointer.y / panel.panel.scale, 1, 1)
        guard let row = server.order.first(where: { $0.layer >= 0 && $0.frame.intersection(point) > 0 }),
              let item = frames.windows.values.first(where: { $0.number == row.alias }),
              !item.isStream, tx.desk.exposed(item.id), !item.ownsFocus(),
              try focus(item, in: frames, sequence: sequence, before: foreground)
        else { return nil }
        try tx.apply(.noticed(item.id))
        return Feedback(tx, "Workspace \(tx.desk.selected)")
    }

    private func discover(_ server: ServerCut, _ frames: NativeFrames, _ tx: Transactions,
                          _ sequence: UInt64, _ pointer: PointerSample?) throws -> Feedback? {
        guard known.count < 65_536 else { throw WMFailure.capacity }
        let appeared = server.order.filter { row in
            row.pid != getpid() && row.layer == 0 && !known.contains(row.alias)
                && row.frame.width >= 120 && row.frame.height >= 80
        }
        let now = Clock.now
        pendingCandidates = pendingCandidates.filter { server.rows[$0.key] != nil }
        guard appeared.count <= 64, pendingCandidates.count <= 128 else { throw WMFailure.capacity }
        for item in appeared where pendingCandidates[item.alias] == nil { pendingCandidates[item.alias] = now }
        guard launching == nil else { return nil }
        let eligible = appeared.filter { row in
            guard let first = pendingCandidates[row.alias] else { return false }
            if now - first >= 6 * Clock.second {
                known.insert(row.alias)
                pendingCandidates[row.alias] = nil
                return false
            }
            if let ticket = arrival, UInt64(row.pid) == ticket.process { return true }
            guard row.pid == foreground else { return false }
            // Unticketed windows retain the stability interval. Schedule
            // the second cut directly instead of waiting for an idle poll.
            guard now >= first + 70 * Clock.ms else {
                requestCut(first + 70 * Clock.ms)
                return false
            }
            return true
        }
        guard !eligible.isEmpty else { return nil }
        var additions: [NativeWindow] = []
        for pid in Set(eligible.map(\.pid)).sorted() {
            guard let application = NSRunningApplication(processIdentifier: pid),
                  application.activationPolicy == .regular, !application.isHidden,
                  let life = try? Lifetime(pid), let handles = try? NativeWindow.windows(life) else { continue }
            for row in eligible where row.pid == pid {
                generation += 1
                if let item = try? NativeWindow(row, server, topology.session, generation: generation,
                                                life: life, handles: handles) {
                    additions.append(item)
                }
            }
        }

        if let ticket = arrival {
            do {
                if let id = try ticket.unique(additions.map(\.id), tick: Clock.now),
                   let item = additions.first(where: { $0.id == id }) {
                    // The process has already been matched to our launch
                    // completion and the window was absent before dispatch.
                    // Require a second coherent AX + CG view of the same
                    // handle, even on the no-delay path. No replay on drift.
                    guard let confirmed = try? item.read(ServerCut(single: item.number)),
                          confirmed.matches(item.initial) else { return nil }
                    let (hint, attention) = try ticket.origin.resolve(on: tx.desk, tick: Clock.now, intent: intent,
                                                                      activation: activation)
                    let origin = ticket.origin.home, active = foreground
                    arrival = nil
                    let prior = tx.visibleSplits
                    let seen = pendingCandidates[item.number]
                    guard let placement = try adopt(item, in: origin, nextTo: hint, frames, tx) else {
                        return Feedback(tx, "Reserved for stream")
                    }
                    if tx.visibleSplits > prior, let seen {
                        tiling.split(firstSeen: seen, submitted: placement.firstSubmission,
                                     plan: placement.planNS, verified: Clock.now)
                    }
                    launches.placed += 1
                    launchProbe.clear()
                    let exposed = tx.desk.exposed(id)
                    if exposed && item.ownsFocus() {
                        // The app activated itself. Record the observation
                        // without issuing a second foreground request.
                        if tx.desk.selection != id { try tx.apply(.noticed(id)) }
                    } else if attention && exposed, activation == ticket.origin.activation,
                              try focus(item, in: frames, sequence: sequence, before: active) {
                        try tx.apply(.noticed(id))
                    }
                    return Feedback(tx, "Placed on \(origin)", land: !exposed && item.ownsFocus())
                }
            } catch WMFailure.ambiguous {
                for item in additions where item.id.process == ticket.process { known.insert(item.number) }
                arrival = nil
                return Feedback(tx, "Launch ambiguous")
            }
        }

        guard sequence == intent, let item = additions.first(where: { $0.ownsFocus() }) else { return nil }
        let destination = item.bundle == "org.keepassxc.keepassxc" ? 20 : tx.desk.selected
        let hint = Placement(anchor: tx.desk.selection?.id, pointer: pointer)
        guard try adopt(item, in: destination, nextTo: hint, frames, tx) != nil else {
            return Feedback(tx, "Reserved for stream")
        }
        if tx.desk.exposed(item.id), item.ownsFocus() { try tx.apply(.noticed(item.id)) }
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
        known.insert(item.number)
        pendingCandidates[item.number] = nil
        return try tx.apply(.arrived(item.id, slot, hint, floating: item.bundle == "com.apple.systempreferences"))
    }
}
