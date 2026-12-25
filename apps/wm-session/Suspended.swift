import AppKit
import OwnerDesktop
import WindowPlanner

// A confirmed invisible window can leave the active tree without being
// declared closed. Its birth and exact retained AX handle remain fenced.
// No title, geometry or PID match can inherit its logical home.
package struct SuspendedHome: Equatable, Sendable {
    package let original: ManagedWindow
    package let slot: Int
    package let floating: Bool
    package init(_ window: ManagedWindow, in desk: OwnerDesk) throws {
        guard let home = desk.home(window), let slot = Slot.number(home),
              let tree = desk.layout.trees[home] else { throw WMFailure.missingWindow }
        original = window
        self.slot = slot
        floating = tree.isFloating(window.id)
    }

    package func returning(_ next: ManagedWindow, sameHandle: Bool) throws -> DesktopEdit {
        guard sameHandle, next.alias == original.alias, next.process == original.process,
              next.birth == original.birth, next.id.session == original.id.session,
              next.id.epoch == original.id.epoch, next.id.generation > original.id.generation
        else { throw WMFailure.identityChanged }
        return .arrived(next, slot, Placement(), floating: floating)
    }
}

struct SuspendedWindow {
    let home: SuspendedHome
    let handle: NativeWindow
    var firstVisible: UInt64?
    var recheck: UInt64 = 0
    var lastAbsent: UInt64?
}

extension Executor {
    // At most one slow AX probe per census. Ordinary invisible windows
    // require no per-frame AX polling. The total retained set is bounded
    // by the same 96-window budget as the live inventory.
    func revisit(_ cut: ServerCut, _ frames: NativeFrames, _ tx: Transactions,
                 sequence: UInt64) throws -> Feedback? {
        let now = Clock.now
        var probed = false
        let aliases = frames.suspended.keys.sorted {
            let a = cut.rows[$0]?.onScreen == true, b = cut.rows[$1]?.onScreen == true
            if a != b { return a }
            return (frames.suspended[$0]?.recheck ?? 0, $0) < (frames.suspended[$1]?.recheck ?? 0, $1)
        }
        for alias in aliases {
            guard sequence == intent, var entry = frames.suspended[alias] else { return nil }
            let prior = entry.handle
            func retire() {
                frames.suspended[alias] = nil
                retiredWindows.retire(alias)
                if let home = tx.pendingHomes[alias], home.identifies(prior.id) { tx.forget(home) }
            }
            let life = try? Lifetime(prior.life.pid)
            if let life, life != prior.life {
                // The old instance has no live authority. A later regular
                // discovery must prove a new birth with no inherited home.
                retire()
                continue
            }
            guard let row = cut.rows[alias], row.onScreen else {
                frames.suspended[alias]?.firstVisible = nil
                if !probed, now >= entry.recheck {
                    probed = true
                    if prior.departure(in: cut, suspect: true) == .absent {
                        if let at = entry.lastAbsent, now >= at + 10 * Clock.ms {
                            retire()
                            continue
                        }
                        entry.lastAbsent = now
                    } else { entry.lastAbsent = nil }
                    frames.suspended[alias]?.lastAbsent = entry.lastAbsent
                    frames.suspended[alias]?.recheck = now + 2 * Clock.second
                }
                continue
            }
            guard row.pid == prior.life.pid, row.manageable else {
                retire()
                known.insert(alias)
                continue
            }
            guard life != nil else { continue }
            frames.suspended[alias]?.lastAbsent = nil
            guard let first = entry.firstVisible else {
                frames.suspended[alias]?.firstVisible = now
                requestCut(now + 12 * Clock.ms)
                continue
            }
            guard now >= first + 12 * Clock.ms, !probed,
                  !frames.hasStream(in: entry.home.slot, desk: tx.desk) else { continue }
            probed = true
            frames.suspended[alias]?.recheck = now
            guard let handles = try? NativeWindow.windows(prior.life),
                  let fresh = try? NativeWindow(row, cut, topology.session, generation: generation + 1,
                                                life: prior.life, handles: handles),
                  let frame = try? fresh.read(ServerCut(single: alias)), frame.matches(fresh.initial),
                  sequence == intent else { continue }
            let sameHandle = CFEqual(fresh.element, prior.element)
            guard sameHandle else {
                // Reopened with another handle. Ordinary discovery proves it, with no inherited home.
                retire()
                known.remove(alias)
                continue
            }
            try frames.authorized()
            generation += 1
            frames.suspended[alias] = nil
            do {
                try frames.admit(fresh)
                try tx.resume(entry.home, as: fresh.id, sameHandle: sameHandle, matched: frame,
                              observeOnly: fresh.isStream, current: { sequence == self.intent })
            } catch {
                guard !tx.uncertain else { throw TrialError.interruptedLayout }
                frames.retire(fresh.id)
                frames.suspended[alias] = entry
                if error is WindowTransition { throw error }
                if let refusal = error as? WMFailure, refusal == .refused { continue }
                throw error
            }
            known.insert(alias)
            pendingCandidates[alias] = nil
            return Feedback(tx, "Returned to \(entry.home.slot)", land: !tx.desk.exposed(fresh.id) && fresh.ownsFocus())
        }
        return nil
    }
}
