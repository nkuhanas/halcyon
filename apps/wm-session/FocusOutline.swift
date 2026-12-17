import AppKit
import HalcyonUI
import OwnerDesktop
import WindowPlanner

/// An observation, never a plan or a request for attention. AX identifies
/// the exact managed lifetime. The same census supplies compositor bounds.
/// A selected slot or a foreground PID on its own is insufficient.
package struct FocusTarget: Equatable, Sendable {
    package let window: ManagedWindow
    package let frame: CGRect
    let drawing: FocusOutline
    let primaryHeight: Int

    package init?(desk: OwnerDesk, focused: ManagedWindow, alias: UInt32, process: pid_t, bounds: Rect) {
        let slot = desk.layout.selected
        guard bounds.valid, alias != 0, UInt64(alias) == focused.alias, process > 1,
              UInt64(process) == focused.process, desk.selection == focused,
              let place = desk.layout.placed(focused, in: slot), place.visible,
              desk.layout.trees[slot]?.mask != .fullscreen(focused.id),
              let screen = desk.screens.first(where: { $0.panel.id == place.display }),
              let primary = desk.screens.first(where: { $0.panel.main }),
              !Screen.parked(bounds, on: desk.screens) else { return nil }

        // At a physical outer edge macOS can retain up to two excess
        // points. Reuse the writer's clipping rule. Never spill onto
        // another display, the rail, or a different desktop.
        let width = min(screen.work.right, bounds.right) - bounds.x
        let height = min(screen.work.bottom, bounds.bottom) - bounds.y
        let clipped = Rect(bounds.x, bounds.y, width, height)
        guard clipped.valid, screen.work.intersection(clipped) == width * height,
              bounds == clipped || Screen.clippedAtEdge(bounds, target: clipped, on: desk.screens)
        else { return nil }
        primaryHeight = primary.bounds.height
        frame = CGRect(x: clipped.x, y: primaryHeight - clipped.bottom, width: width, height: height)
        guard let drawing = FocusOutline(frame: frame) else { return nil }
        self.drawing = drawing
        window = focused
    }
}

/// Read back the compositor stack above a single observed window.
/// An overlapping float above the group is fine. A strip in front of
/// such a float or behind the target is not. Ignore unrelated displays.
package struct OutlineStack {
    private let target: FocusTarget
    private let owner: pid_t
    private var remaining: [UInt32: Rect]
    private var actualLayer: Int?
    private var complete = false
    private var failed = false
    private let base: WorkspaceLayer
    package private(set) var plane: OutlinePlane

    package init?(_ focus: FocusTarget, owner: pid_t, panels: [UInt32], elevated: Bool = false) {
        // Before the first submission, still establish whether another
        // window occludes this one. Absence of strips cannot verify a draw.
        guard panels.isEmpty || (panels.count == 4 && !panels.contains(0) && Set(panels).count == 4)
        else { return nil }
        self.owner = owner
        base = elevated ? .floating : .tiled
        plane = elevated ? .exposedFloat : .exposed
        target = focus
        remaining = Dictionary(uniqueKeysWithValues: zip(panels, focus.drawing.strips).map { number, strip in
            let f = strip.frame
            return (number, Rect(Int(f.minX), focus.primaryHeight - Int(f.maxY), Int(f.width), Int(f.height)))
        })
    }

    package mutating func visit(_ id: UInt32, pid: pid_t, frame: Rect, layer: Int) {
        guard !complete else { return }
        if UInt64(id) == target.window.alias {
            complete = true
            if layer != base.rawValue || pid <= 1 || UInt64(pid) != target.window.process { failed = true }
        } else if let expected = remaining.removeValue(forKey: id) {
            if pid != owner || frame != expected || (actualLayer != nil && actualLayer != layer) { failed = true }
            actualLayer = layer
        } else if (base.rawValue...(base.rawValue + 1)).contains(layer) {
            let rect = CGRect(x: frame.x, y: target.primaryHeight - frame.bottom,
                              width: frame.width, height: frame.height)
            if target.frame.intersects(rect) {
                // Continue checking for occluders even after a failed
                // readback. A repair must use the safe plane for this cut.
                plane = base == .floating ? .relativeFloat : .relative
                if actualLayer != nil { failed = true }
            }
        }
    }

    package var verified: Bool {
        complete && !failed && remaining.isEmpty && actualLayer == plane.rawValue
    }
}

struct OutlineObservation: Sendable {
    let target: FocusTarget
    let plane: OutlinePlane
    let verified: Bool

    init?(_ item: NativeWindow, _ tx: Transactions, _ cut: ServerCut, panels: [UInt32]) {
        guard !tx.uncertain, !item.isStream, let row = cut.rows[item.number], row.manageable, row.onScreen,
              let subject = FocusTarget(desk: tx.desk, focused: item.id, alias: row.alias,
                                        process: row.pid, bounds: row.frame),
              var stack = OutlineStack(subject, owner: getpid(), panels: panels, elevated: row.workspaceFloat) else { return nil }
        // The main census must include hidden rows for lifetime fences.
        // Its optionAll order is unspecified. Rejoin the visible stack
        // even on the first draw, before selecting a panel level.
        guard let visible = try? ServerCut(atOrAbove: item.number),
              visible.rows[item.number] == row else { return nil }
        for window in visible.order {
            stack.visit(window.alias, pid: window.pid, frame: window.frame, layer: window.layer)
            if window.alias == item.number { break }
        }
        target = subject
        plane = stack.plane
        verified = stack.verified
    }
}

/// Only state and bounded counters enter health reports. A missed readback
/// can suppress a decoration but never stop a desktop or trigger an AX write.
package struct OutlineHealth: Equatable, Codable, Sendable {
    package enum Phase: String, Codable, Sendable { case disabled, idle, submitted, verified, withheld }
    package fileprivate(set) var phase: Phase = .idle
    package fileprivate(set) var submissions = 0
    package fileprivate(set) var confirmations = 0
    package fileprivate(set) var holds = 0
}

package struct OutlineState {
    package enum Change: Equatable { case keep, present, hide }
    package private(set) var health = OutlineHealth()
    package private(set) var target: FocusTarget?
    private var observed: UInt64 = 0
    private var retryAt: UInt64 = 0
    private var attempts = 0
    private var nextDragCheck: UInt64 = 0
    private var plane: OutlinePlane = .relative

    package init() {}

    package var displayed: Bool { health.phase == .submitted || health.phase == .verified }

    // A drag can be a selection within a window. Coalesce movement hints
    // into the ordinary census without storing pointer coordinates.
    package mutating func checkDrag(at now: UInt64) -> Bool {
        guard displayed, now >= nextDragCheck else { return false }
        nextDragCheck = now + 64 * Clock.ms
        return true
    }

    package static func admits(_ subject: FocusTarget, selected: ManagedWindow?, foreground: pid_t?,
                                local: Bool, current: Bool, started: UInt64, now: UInt64) -> Bool {
        current && local && selected == subject.window && foreground == pid_t(exactly: subject.window.process)
            && now >= started && now - started < 250 * Clock.ms
    }

    package mutating func clear(enabled: Bool) -> Change {
        let hide = displayed
        nextDragCheck = 0
        health.phase = enabled ? .idle : .disabled
        target = nil
        attempts = 0
        return hide ? .hide : .keep
    }

    package mutating func expire(at now: UInt64) -> Change {
        guard target != nil, now >= observed, now - observed >= 1_250 * Clock.ms else { return .keep }
        return clear(enabled: true)
    }

    package mutating func update(_ subject: FocusTarget, verified: Bool, now: UInt64,
                                 pressed: Bool = false, plane: OutlinePlane = .relative) -> Change {
        // Only maintain an already displayed, identical lifetime and
        // frame through a press. A genuine move withdraws the old strips.
        // A different target has to qualify afresh after button release.
        if pressed && target != subject { return clear(enabled: true) }
        observed = now
        if target != subject || self.plane != plane {
            target = subject
            self.plane = plane
            attempts = 0
        } else if health.phase == .withheld {
            return .keep
        } else if verified {
            if health.phase != .verified { health.confirmations += 1 }
            health.phase = .verified
            attempts = 0
            return .keep
        } else if health.phase == .submitted && now < retryAt {
            return .keep
        }
        guard attempts < 2 else {
            health.phase = .withheld
            health.holds += 1
            return .hide
        }
        attempts += 1
        health.phase = .submitted
        health.submissions += 1
        retryAt = now + 32 * Clock.ms
        return .present
    }
}
