import AppKit
import HalcyonAppearance
import HalcyonUI
import SuiteModel

/// Nonactivating one-hour controls. Longer intervals and startup policy
/// belong to Settings. Reuse the same panel, palette and controls as the clock.
@MainActor package final class PowerCard: NSView {
    package static let size = CGSize(width: 366, height: 205)
    package let display: UInt32
    private let style: PanelPalette
    private let state, battery, timer: NSTextField
    private let system, displayTimer, stop: PanelButton
    private var active: UUID?

    package init(theme: DesktopTheme, display: UInt32, request: @escaping (MachineAction) -> Void,
                 close: @escaping () -> Void) {
        let palette = PanelPalette(theme)
        style = palette
        self.display = display
        state = palette.label("", 16, .semibold)
        battery = palette.label("", 12.5, tint: palette.muted)
        timer = palette.label("", 12.5, .medium, tint: palette.accent, numbers: true)
        system = PanelButton("Mac", palette)
        displayTimer = PanelButton("Mac + display", palette)
        stop = PanelButton("End timer", palette)
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        appearance = palette.appearance
        func add(_ view: NSView, x: CGFloat = 17, y: CGFloat, w: CGFloat = 332, h: CGFloat = 19) {
            view.frame = CGRect(x: x, y: y, width: w, height: h)
            addSubview(view)
        }
        let dismiss = PanelButton("✕", palette)
        dismiss.actionBlock = close
        dismiss.setAccessibilityLabel("Close Power")
        add(dismiss, x: 327, y: 5, w: 28, h: 26)
        add(state, y: 48, h: 22)
        add(battery, y: 72)
        add(timer, y: 93)
        add(palette.label("Keep awake for an hour", 12.5, .medium), y: 129)
        system.actionBlock = { request(.keepAwake(.system, .hour)) }
        displayTimer.actionBlock = { request(.keepAwake(.display, .hour)) }
        stop.actionBlock = { [weak self] in if let id = self?.active { request(.endHold(id)) } }
        add(system, y: 157, w: 78, h: 31)
        add(displayTimer, x: 101, y: 157, w: 136, h: 31)
        add(stop, x: 243, y: 157, w: 106, h: 31)
    }

    package func refresh(_ power: PowerReading, at now: UInt64) {
        let fresh = power.fresh(at: now)
        state.stringValue = fresh ? power.summary : "Waiting for a current reading"
        battery.stringValue = fresh ? power.batteryLine : "Power readings unavailable"
        timer.stringValue = power.timer(at: now)
        active = power.hold?.id
        system.isEnabled = active == nil && fresh && power.disabled == false && power.change != .working
        displayTimer.isEnabled = system.isEnabled
        stop.isEnabled = active != nil
    }

    required init?(coder: NSCoder) { nil }
    override public var isFlipped: Bool { true }
    override public func draw(_ dirtyRect: NSRect) {
        style.drawPanel(bounds)
        style.band(bounds, title: "Power", icon: "bolt", reserve: 48)
        style.line.withAlphaComponent(0.72).setFill()
        NSRect(x: 16, y: 120, width: bounds.width - 32, height: 1).fill()
    }
}
