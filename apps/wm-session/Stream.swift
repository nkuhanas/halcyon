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
    func observeStream(_ frames: NativeFrames, _ tx: Transactions, _ sequence: UInt64) throws -> Feedback? {
        guard sequence == intent, departures.pending.isEmpty, launching == nil, arrival == nil,
              NSEvent.pressedMouseButtons == 0 else {
            streamFit.reset()
            return nil
        }
        let slot = tx.desk.layout.selected
        guard let tree = tx.desk.layout.trees[slot], !tree.members.isEmpty else {
            streamFit.reset()
            return bindStream(frames, tx, sequence)
        }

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

    // Binding itself is always read-only. Preserve a usable home and a
    // checkpoint even if the video surface cannot accept the work area.
    private func bindStream(_ frames: NativeFrames, _ tx: Transactions, _ sequence: UInt64) -> Feedback? {
        let slot = tx.desk.selected, epoch = activation
        guard tx.desk.layout.trees[Slot.id(slot)]?.members.isEmpty == true,
              let pid = foreground, !frames.windows.values.contains(where: { $0.life.pid == pid }),
              let life = try? Lifetime(pid), let server = try? ServerCut(),
              let handles = try? NativeWindow.windows(life) else { return nil }
        guard let bound = tx.desk.layout.panel(for: Slot.id(slot)),
              let panel = topology.screens.first(where: { $0.panel.id == bound.id }) else { return nil }
        // A background discovery hint is not ownership. Uniqueness must
        // hold across displays and the same activation must still be live.
        let rows = server.order.filter {
            $0.layer == 0 && $0.pid == pid && $0.frame.width >= 120 && $0.frame.height >= 80
                && !Screen.parked($0.frame, on: topology.screens)
        }
        generation += 1
        guard rows.count == 1, let row = rows.first, row.frame.intersection(panel.work) > 0,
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
