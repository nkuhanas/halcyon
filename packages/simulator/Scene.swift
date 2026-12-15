import DesktopCore

// Numbers and PIDs are aliases. The opaque instance, including the login and
// epoch, is the identity. A PID only identifies its process together with birth.
package struct SimDisplay: Hashable, Sendable {
    package let number: UInt64
    package let id: DisplayID

    package init(number: UInt64, id: DisplayID) {
        self.number = number
        self.id = id
    }
}

package struct SimIdentity: Hashable, Sendable {
    package let window: UInt64
    package let id: WindowID
    package let pid: UInt64
    package let birth: UInt64

    package init(window: UInt64, id: WindowID, pid: UInt64, birth: UInt64) {
        self.window = window
        self.id = id
        self.pid = pid
        self.birth = birth
    }
}

package struct SimFrame: Equatable, Sendable {
    package let x, y, width, height: Int

    package init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    var valid: Bool {
        width > 0 && height > 0 && !x.addingReportingOverflow(width).overflow
            && !y.addingReportingOverflow(height).overflow
    }
}

package struct SimWindow: Equatable, Sendable {
    package enum Mode: Sendable { case tile, float, parked }
    package enum Visibility: Sendable { case visible, hidden, suspended }

    package let id: SimIdentity
    package let space: SpaceID
    package let display: SimDisplay?
    package let frame: SimFrame?
    package let mode: Mode
    package let visibility: Visibility

    package init(
        id: SimIdentity, space: SpaceID, display: SimDisplay?, frame: SimFrame?,
        mode: Mode = .tile, visibility: Visibility = .visible
    ) {
        self.id = id
        self.space = space
        self.display = display
        self.frame = frame
        self.mode = mode
        self.visibility = visibility
    }
}

package enum SimReason: String, Error, Sendable {
    case invalidScene, invalidFrame, invalidLifetime, conflictingVisibility, wrongContext
    case stalePlan, staleOperation, busy, interference, capacity, badFault
    case changedWriter, writerActive, writerUnconfirmed, sourceGap, needsAdoption
    case held, lostReadback, lateResult, interrupted, mismatch, readbackMatched
}

package struct SimScene: Equatable, Sendable {
    static let windowLimit = 16_384
    package let displays: [SimDisplay]
    package let windows: [SimWindow]

    package init(displays: [SimDisplay], windows: [SimWindow]) {
        self.displays = displays.sorted { $0.number < $1.number }
        self.windows = windows.sorted { $0.id.window < $1.id.window }
    }

    // Only canonicalize at external boundaries. The ledger can merge verified
    // changes directly into its ordered storage without sorting untouched rows.
    init(ordered displays: [SimDisplay], rows: [SimWindow]) {
        self.displays = displays
        self.windows = rows
    }

    func validate(in session: SessionID, epoch: UInt64) throws(SimReason) {
        guard (1...64).contains(displays.count), windows.count <= Self.windowLimit else { throw .capacity }
        guard (1...64).contains(session.rawValue.utf8.count), epoch > 0 else { throw .wrongContext }
        var panels = Set<DisplayID>()
        var aliases = Set<UInt64>()
        for display in displays {
            guard display.id.session == session, display.id.epoch == epoch else { throw .wrongContext }
            guard display.number > 0, display.id.generation > 0, panels.insert(display.id).inserted,
                aliases.insert(display.number).inserted
            else { throw .invalidLifetime }
        }

        var identities = Set<WindowID>()
        identities.reserveCapacity(windows.count)
        var births: [UInt64: UInt64] = [:]
        var visible: [DisplayID: SpaceID] = [:]
        var locations: [SpaceID: DisplayID] = [:]
        var previous: UInt64?
        for window in windows {
            let id = window.id
            guard id.id.session == session, id.id.epoch == epoch else { throw .wrongContext }
            guard id.window > 0, previous != id.window, id.pid > 0, id.birth > 0, id.id.generation > 0,
                identities.insert(id.id).inserted, births[id.pid, default: id.birth] == id.birth
            else { throw .invalidLifetime }
            previous = id.window
            births[id.pid] = id.birth
            guard !window.space.rawValue.isEmpty, window.space.rawValue.utf8.count <= 128 else {
                throw .invalidScene
            }
            if let frame = window.frame, !frame.valid { throw .invalidFrame }
            if let display = window.display, !displays.contains(display) { throw .invalidLifetime }
            switch window.visibility {
            case .visible:
                guard let display = window.display, window.frame != nil, window.mode != .parked,
                    visible[display.id, default: window.space] == window.space,
                    locations[window.space, default: display.id] == display.id
                else { throw .conflictingVisibility }
                visible[display.id] = window.space
                locations[window.space] = display.id
            case .hidden:
                break
            case .suspended:
                guard window.display == nil else { throw .conflictingVisibility }
            }
        }
    }

    // Both sides of a transfer travel together. A no-op stays empty.
    func changes(to next: SimScene) -> [SimEdit] {
        var changes: [SimEdit] = []
        var i = 0
        var j = 0
        while i < windows.count || j < next.windows.count {
            if j == next.windows.count
                || (i < windows.count && windows[i].id.window < next.windows[j].id.window)
            {
                changes.append(SimEdit(before: windows[i], after: nil))
                i += 1
            } else if i == windows.count || next.windows[j].id.window < windows[i].id.window {
                changes.append(SimEdit(arrival: next.windows[j]))
                j += 1
            } else {
                if windows[i] != next.windows[j] {
                    changes.append(SimEdit(before: windows[i], after: next.windows[j]))
                }
                i += 1
                j += 1
            }
        }
        return changes
    }

    func merging(_ edits: [SimEdit], displays: [SimDisplay]) -> SimScene? {
        guard !edits.isEmpty else { return SimScene(ordered: displays, rows: windows) }
        var rows: [SimWindow] = []
        rows.reserveCapacity(windows.count + edits.count)
        var i = 0
        for edit in edits {
            while i < windows.count && windows[i].id.window < edit.alias {
                rows.append(windows[i])
                i += 1
            }
            if let before = edit.before {
                guard i < windows.count, windows[i] == before else { return nil }
                i += 1
            } else if i < windows.count && windows[i].id.window == edit.alias {
                return nil
            }
            if let after = edit.after { rows.append(after) }
        }
        rows.append(contentsOf: windows[i...])
        return SimScene(ordered: displays, rows: rows)
    }
}

package struct SimEdit: Equatable, Sendable {
    let alias: UInt64
    package let before: SimWindow?
    package let after: SimWindow?

    init(before: SimWindow, after: SimWindow?) {
        alias = before.id.window
        self.before = before
        self.after = after
    }

    init(arrival: SimWindow) {
        alias = arrival.id.window
        before = nil
        after = arrival
    }
}
