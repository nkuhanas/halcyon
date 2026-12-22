import AppKit
import DesktopProfile
import HalcyonAppearance
import HalcyonUI
import WindowPlanner

/// Owned by the existing resident controller. No new clock, AX client,
/// activation, child-window relationship or changes to third-party frames.
@MainActor
final class FocusDecoration {
    private let surfaces = OutlineSurfaces()
    private let themes: ThemeSelection
    private let preference: OutlineSelection
    private var state = OutlineState()
    private(set) var generation: UInt64 = 0

    var enabled: Bool { preference.current == .on }
    var displayed: Bool { state.displayed }
    var panels: [UInt32]? {
        guard enabled else { return nil }
        // Hidden panels never need a z-order audit.
        return displayed ? surfaces.numbers : []
    }
    var health: OutlineHealth { state.health }

    init(_ profile: DesktopProfile, refresh: @escaping () -> Void) {
        themes = ThemeSelection(profile: profile.id, base: profile.theme)
        preference = OutlineSelection(profile: profile.id)
        themes.observe { [weak self] _ in
            // Wait for a current observation instead of ordering against
            // a remembered window number during an appearance change.
            self?.clear()
            refresh()
        }
        preference.observe { [weak self] _ in
            self?.clear()
            refresh()
        }
        clear()
    }

    func wake() {
        themes.refresh()
        preference.refresh()
        clear()
    }

    func stop() {
        preference.stop()
        themes.stop()
        clear()
        surfaces.close()
    }

    // A same-app AX focus or geometry change may arrive while the
    // executor is reading the old window. Never publish that older cut.
    func invalidate() { generation &+= 1 }

    func clear() {
        invalidate()
        if state.clear(enabled: enabled) == .hide { surfaces.hide() }
    }

    func checkDrag(at now: UInt64) -> Bool { state.checkDrag(at: now) }

    func expire(_ now: UInt64) {
        if state.expire(at: now) == .hide { surfaces.hide() }
    }

    // Return a single request to check order. The next normal census can
    // satisfy it. A mismatch never schedules more than one correction.
    func receive(_ observation: OutlineObservation?, selected: ManagedWindow?, current: Bool,
                 pressed: Bool, since start: UInt64, generation: UInt64) -> Bool {
        guard generation == self.generation, enabled else { return false }
        let now = Clock.now
        guard current, let observation, let app = NSWorkspace.shared.frontmostApplication, !app.isTerminated,
              OutlineState.admits(observation.target, selected: selected, foreground: app.processIdentifier,
                                  local: ForegroundGuard(app.bundleIdentifier) != .locked, current: current,
                                  started: start, now: now) else {
            clear()
            return false
        }
        let target = observation.target
        switch state.update(target, verified: observation.verified, now: now,
                            pressed: pressed, plane: observation.plane) {
        case .keep: return false
        case .hide: surfaces.hide(); return false
        case .present:
            surfaces.show(target.drawing, theme: themes.current, above: Int(target.window.alias),
                          plane: observation.plane)
            return true
        }
    }

    // An ignored-mouse window can still appear in window-number queries.
    // Look below only our own decoration. A menu or a foreign surface
    // remains an obstruction, even within two points of the focused edge.
    static func hit(at point: CGPoint) -> UInt64 {
        var number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        if number > 0, let panel = NSApp.window(withWindowNumber: number) as? SurfacePanel,
           panel.role == .decoration {
            number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: number)
        }
        return UInt64(exactly: number) ?? 0
    }
}
