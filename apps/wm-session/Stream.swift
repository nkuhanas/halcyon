import AppKit
import DesktopProfile
import OwnerDesktop
import WindowPlanner

// Moonlight publishes an initial video surface before Qt settles its size.
// Require a stable pair on the same activation. Do not chase live resizes
// or spin a timer after a refusal. Only a new activation can try again.
package struct StreamFit {
    package enum Step: Equatable { case wait(UInt64), fit, held }
    private var candidate: (window: ManagedWindow, activation: UInt64, frame: Rect, since: UInt64)?
    private var offered = false
    package init() {}

    package mutating func reset() { self = Self() }

    package static func replaced(_ window: UInt32, by visible: [UInt32]) -> Bool {
        visible.count == 1 && visible[0] != window
    }

    package mutating func next(_ window: ManagedWindow, activation: UInt64, frame: Rect,
                               now: UInt64) -> Step {
        let delay = 100 * Clock.ms
        if let prior = candidate, prior.window == window, prior.activation == activation {
            guard !offered, now >= prior.since else { return .held }
            if prior.frame == frame {
                let due = prior.since + delay
                guard now >= due else { return .wait(due) }
                offered = true
                return .fit
            }
        }
        candidate = (window, activation, frame, now)
        offered = false
        return .wait(now + delay)
    }
}

extension Executor {
    /// The focused stream gets the same passive outline read as a tile.
    func streamOutline(_ frames: NativeFrames, _ tx: Transactions, panels: [UInt32]?) -> OutlineObservation? {
        guard FocusRead(shielded: Clock.now < focusShieldUntil, pressed: NSEvent.pressedMouseButtons != 0,
                        panels: panels) != .skip,
              let panels, let item = front(frames), item.isStream, tx.desk.exposed(item.id),
              let cut = try? ServerCut() else { return nil }
        return OutlineObservation(item, tx, cut, panels: panels)
    }

    func observeStream(_ frames: NativeFrames, _ tx: Transactions, _ sequence: UInt64) throws -> Feedback? {
        let placed = frames.windows.values.contains { $0.life.pid == foreground }
        guard sequence == intent, departures.pending.isEmpty, launching == nil, arrival == nil,
              NSEvent.pressedMouseButtons == 0 else {
            if !placed, launching != nil || arrival != nil { waits(.launch) }
            streamFit.reset()
            return nil
        }
        let slot = tx.desk.layout.selected
        let tree = tx.desk.layout.trees[slot]
        if !placed {
            streamFit.reset()
            let bound = bindStream(frames, tx, sequence)
            waits(bound != nil ? .unfocused : tree?.members.isEmpty == false ? .occupied : .unmatched)
            return bound
        }
        let focused = front(frames)
        waits(focused == nil ? .unfocused : nil)
        // Focus on a stream shown on another display selects its workspace, as for any window.
        if Clock.now >= focusShieldUntil, let item = focused, item.isStream,
           tx.desk.selection != item.id, tx.desk.exposed(item.id) {
            streamFit.reset()
            guard try tx.notice(item.id, current: { sequence == self.intent }) else { return nil }
            return Feedback(tx, "Workspace \(tx.desk.selected)")
        }
        guard let tree else { return nil }

        // A previous release or a rejoin can also leave an observed stream
        // floating. A hidden stream is never moved by an observation.
        guard tree.members.count == 1, let id = tx.desk.selection, tree.isFloating(id.id),
              let item = frames.windows[id], item.isStream, item.life.pid == foreground,
              ProfileSnapshot.installed?.profile.floats(item.bundle) == false, admissions.admits(id),
              let panel = tx.desk.screens.first(where: { tx.desk.layout.visible[$0.panel.id] == slot })
        else { return nil }
        let epoch = activation
        guard let cut = try? ServerCut(), let row = cut.rows[item.number],
              row.onScreen, row.pid == item.life.pid, row.layer == 0,
              panel.work.intersection(row.frame) > 0, !Screen.parked(row.frame, on: tx.desk.screens),
              cut.order.filter({ $0.pid == row.pid && $0.layer == 0 && $0.frame.width >= 120 &&
                  $0.frame.height >= 80 && $0.frame.intersection(panel.work) > 0 }).count == 1 else {
            streamFit.reset()
            return nil
        }
        guard item.ownsFocus(), sequence == intent, activation == epoch else {
            streamFit.reset()
            return nil
        }
        switch streamFit.next(id, activation: epoch, frame: row.frame, now: Clock.now) {
        case .wait(let due): requestCut(due)
        case .held: break
        case .fit:
            let tiled = try tx.tileStream(id, observed: row.frame, holds: &admissions) {
                guard self.intent == sequence, self.activation == epoch, NSEvent.pressedMouseButtons == 0,
                      item.ownsFocus(), self.intent == sequence, self.activation == epoch
                else { throw WMFailure.focusChanged }
            }
            return Feedback(tx, tiled ? "Stream tiled" : "Stream kept its frame")
        }
        return nil
    }

    private func surfaces(of pid: pid_t, in server: ServerCut) -> [ServerCut.Row] {
        server.order.filter {
            $0.layer == 0 && $0.pid == pid && $0.frame.width >= 120 && $0.frame.height >= 80
                && !Screen.parked($0.frame, on: topology.screens)
        }
    }

    /// Moonlight connects in one window, then hides it and plays the video in another.
    func replacedStream(_ frames: NativeFrames, _ tx: Transactions) -> Bool {
        guard let id = tx.desk.selection, let item = frames.windows[id], item.isStream, item.life.pid == foreground,
              (try? ServerCut(single: item.number))?.rows[item.number]?.onScreen != true,
              let server = try? ServerCut() else { return false }
        return StreamFit.replaced(item.number, by: surfaces(of: item.life.pid, in: server).map(\.alias))
    }

    // Binding itself is always read-only. Preserve a usable home and a
    // checkpoint even if the video surface cannot accept the work area.
    private func bindStream(_ frames: NativeFrames, _ tx: Transactions, _ sequence: UInt64) -> Feedback? {
        let epoch = activation
        guard let pid = foreground, !frames.windows.values.contains(where: { $0.life.pid == pid }),
              let life = try? Lifetime(pid), let server = try? ServerCut(),
              let handles = try? NativeWindow.windows(life) else { return nil }
        // A background discovery hint is not ownership. Uniqueness must
        // hold across displays and the same activation must still be live.
        let rows = surfaces(of: pid, in: server)
        generation += 1
        guard rows.count == 1, let row = rows.first else { return nil }
        // The empty workspace shown where the stream opened, the selected one first.
        let empty = topology.screens.filter { row.frame.intersection($0.work) > 0 }
            .compactMap { tx.desk.layout.visible[$0.panel.id].flatMap(Slot.number) }
            .filter { tx.desk.layout.trees[Slot.id($0)]?.members.isEmpty == true }
        guard let slot = empty.contains(tx.desk.selected) ? tx.desk.selected : empty.first,
              tx.mayDiscover(row.alias),
              let stream = try? NativeWindow(row, server, topology.session, generation: generation, life: life,
                                             handles: handles),
              stream.isStream, sequence == intent, activation == epoch, admissions.admits(stream.id) else { return nil }
        do {
            try frames.admit(stream)
            do {
                try tx.bindVideo(stream.id, slot: slot, matched: stream.initial) {
                    self.foreground == pid && self.intent == sequence && self.activation == epoch &&
                        NSEvent.pressedMouseButtons == 0
                }
            } catch {
                frames.retire(stream.id)
                return nil
            }
        } catch { return nil }
        known.insert(row.alias)
        pendingCandidates[row.alias] = nil
        requestCut(Clock.now)
        return Feedback(tx, "Moonlight")
    }
}
