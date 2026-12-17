import AppKit
import OwnerDesktop
import WindowPlanner

// The ordinary census supplies the rows. No new timers, processes or
// enumeration per missing window. A budget belongs to a single alias and
// cannot be exhausted by another application.
package struct HomeRetries {
    package enum Evidence: Equatable {
        case retired                // positive identity conflict
        case missing                // no row in the complete WindowServer cut
        case unavailable            // hidden, inaccessible, or temporarily busy
        case visible(Rect)

        package static func classify(_ home: NativeLedger.Home, owner: pid_t?, birth: UInt64?,
                                     visible: Rect?) -> Evidence {
            if let owner, owner != home.pid { return .retired }
            if let birth, birth != home.birth { return .retired }
            guard owner != nil else { return .missing }
            guard birth != nil, let visible else { return .unavailable }
            return .visible(visible)
        }
    }

    private struct Track {
        var frame: Rect?
        var absent: UInt64?
        var lastAbsent: UInt64?
        var due: UInt64 = 0
        var delay: UInt64 = 120 * Clock.ms
    }
    private var tracks: [UInt32: Track] = [:]
    package init() {}

    package struct Work {
        package fileprivate(set) var retired = Set<UInt32>()
        package fileprivate(set) var checkAbsence: UInt32?
        package fileprivate(set) var probe: UInt32?
        package fileprivate(set) var next: UInt64?
    }

    package mutating func inspect(_ rows: [UInt32: Evidence], now: UInt64) -> Work {
        var work = Work()
        tracks = tracks.filter { rows[$0.key] != nil }
        var candidates: [(UInt64, UInt32)] = []
        for (alias, status) in rows {
            var entry = tracks[alias] ?? Track()
            switch status {
            case .retired:
                work.retired.insert(alias)
                tracks[alias] = nil
                continue
            case .missing:
                // A long sleep, blocked census or display interruption is
                // not evidence of closure. Only continuous all-window cuts
                // can request an independent, direct absence check.
                if let last = entry.lastAbsent, now > last + 2 * Clock.second { entry.absent = nil }
                entry.absent = entry.absent ?? now
                entry.lastAbsent = now
                entry.frame = nil
                if let since = entry.absent, now >= since + 30 * Clock.second {
                    work.checkAbsence = min(work.checkAbsence ?? alias, alias)
                }
            case .unavailable:
                entry = Track()
            case .visible(let frame):
                if entry.frame != frame {
                    entry = Track(frame: frame, due: now + 24 * Clock.ms)
                }
                candidates.append((entry.due, alias))
            }
            tracks[alias] = entry
        }
        if let alias = work.checkAbsence { tracks[alias] = nil }
        // Oldest ready first, then stable alias order. One AX candidate
        // per turn, back off failed probes without starving other apps.
        for (due, alias) in candidates.sorted(by: { $0 < $1 }) {
            if due <= now, work.probe == nil, var entry = tracks[alias] {
                work.probe = alias
                entry.due = now + entry.delay
                entry.delay = min(entry.delay * 4, 8 * Clock.second)
                tracks[alias] = entry
            } else {
                work.next = max(now + 16 * Clock.ms, due)
                break
            }
        }
        return work
    }
}

extension Executor {
    func recoverHomes(_ server: ServerCut, _ frames: NativeFrames, _ tx: Transactions,
                      sequence: UInt64) throws -> Feedback? {
        guard sequence == intent, NSEvent.pressedMouseButtons == 0 else { return nil }
        var rows: [UInt32: HomeRetries.Evidence] = [:]
        for (alias, home) in tx.pendingHomes where frames.suspended[alias] == nil {
            // Retained elements have a stronger identity proof and always
            // take the separate same-handle path in Suspended.swift.
            let row = server.rows[alias]
            let frame = row.flatMap { $0.onScreen && $0.layer == 0 ? $0.frame : nil }
            rows[alias] = .classify(home, owner: row?.pid, birth: (try? Lifetime(home.pid))?.birth, visible: frame)
        }
        let work = homeRetries.inspect(rows, now: Clock.now)
        if !work.retired.isEmpty { try frames.authorized() }
        for alias in work.retired {
            if let home = tx.pendingHomes[alias] { tx.forget(home) }
        }
        if let alias = work.checkAbsence, let home = tx.pendingHomes[alias] {
            // A malformed or zero-size row does not make it into a cut.
            // Only a successful query containing zero rows proves absence.
            if let result = CGWindowListCopyWindowInfo(.optionIncludingWindow, alias), CFArrayGetCount(result) == 0 {
                try frames.authorized()
                tx.forget(home)
            }
        }
        requestCut(work.next)
        // A deadline fences the next slow call. It cannot interrupt a native call in progress.
        let deadline = Clock.now + 120 * Clock.ms
        func check() throws {
            guard sequence == intent, Clock.now < deadline, NSEvent.pressedMouseButtons == 0,
                  ForegroundGuard.current == .local else { throw WMFailure.stale }
        }
        guard let alias = work.probe, let home = tx.pendingHomes[alias],
              let row = server.rows[alias], let life = try? Lifetime(home.pid), life.birth == home.birth,
              !frames.hasStream(in: home.slot, desk: tx.desk), sequence == intent,
              let handles = try? NativeWindow.windows(life, checking: check), sequence == intent else { return nil }
        generation += 1
        guard let window = try? NativeWindow(row, server, topology.session, generation: generation,
                                             life: life, handles: handles, retained: Array(frames.windows.values),
                                             checking: check),
              !window.isStream || tx.desk.layout.trees[Slot.id(home.slot)]?.members.isEmpty == true,
              sequence == intent, admissions.admits(window.id) else { return nil }
        let confirmed = home.confirmDisplacement(window, row: row, screens: topology.screens, checking: check)
        guard home.resident(window.id, frame: row.frame, screens: topology.screens, confirmed: confirmed) != nil,
              (try? check()) != nil else { return nil }
        try frames.authorized()
        do {
            try frames.admit(window)
            try tx.reconnect(window.id, matched: window.initial, confirmed: confirmed) {
                (try? check()) != nil
            }
        } catch {
            // This path has no setters. A slow or ambiguous application
            // cannot bounce the writer or take over a different workspace.
            frames.retire(window.id)
            try frames.authorized()
            return nil
        }
        known.insert(alias)
        pendingCandidates[alias] = nil
        return Feedback(tx, "Reconnected on \(home.slot)")
    }
}
