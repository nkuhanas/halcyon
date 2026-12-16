import AppKit
import HalcyonUI
import HalcyonAppearance

/// A clock popover has no access to preferences, the session or the desktop.
/// The owner wires explicit actions. Fixtures use in-memory callbacks.
@MainActor
package final class BarDetails: NSView {
    private let palette: PanelPalette
    private let summaryLine, healthLine: NSTextField
    package let displayID: UInt32?
    private var outlineButton: PanelSwitch?

    package static var size: CGSize {
        CGSize(width: 354, height: 193 + CGFloat(DesktopTheme.allCases.count) * 43)
    }

    package init(theme: DesktopTheme, summary: String = "", workspace: String = "", policy: String = "", login: Bool,
                 displayID: UInt32? = nil, activity: (() -> Void)? = nil,
                 outline: OutlineMode = .standard, setOutline: ((OutlineMode) -> Void)? = nil,
                 choose: @escaping (DesktopTheme) -> Void, stop: @escaping () -> Void, close: @escaping () -> Void) {
        let style = PanelPalette(theme)
        palette = style
        self.displayID = displayID
        summaryLine = style.label(summary, 12.5, tint: style.muted)
        healthLine = style.label(workspace + "  ·  " + policy, 12.5, tint: style.muted)
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        appearance = NSAppearance(named: .darkAqua)

        func add(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            view.frame = CGRect(x: x, y: y, width: w, height: h)
            addSubview(view)
        }
        let w = bounds.width
        add(style.label("Halcyon", 18, .semibold), 18, 13, w - (activity == nil ? 85 : 160), 24)
        if let activity {
            let history = PanelButton("Activity", style)
            history.actionBlock = activity
            history.setAccessibilityLabel("Show Halcyon activity")
            history.toolTip = "Right-click the clock to open activity directly"
            add(history, w - 131, 15, 78, 25)
        }
        add(summaryLine, 18, 41, w - 36, 17)
        add(healthLine, 18, 60, w - 36, 17)
        let dismiss = PanelButton("✕", style)
        dismiss.actionBlock = close
        dismiss.setAccessibilityLabel("Close bar settings")
        add(dismiss, w - 44, 15, 26, 25)

        add(style.label("THEME", 10.5, .semibold, tint: style.accent), 18, 98, w - 36, 16)
        if let setOutline {
            let control = PanelSwitch("Focus outline", style, on: outline == .on)
            control.toolTip = "Outline the focused window in this profile"
            control.actionBlock = { [weak control] in
                guard let control else { return }
                setOutline(control.on ? .off : .on)
            }
            outlineButton = control
            add(control, w - 156, 91, 140, 26)
        }
        for (index, option) in DesktopTheme.allCases.enumerated() {
            let row = style.themeRow(option)
            row.actionBlock = { choose(option) }
            add(row, 16, 120 + 43 * CGFloat(index), w - 32, 37)
        }

        let button = PanelButton(login ? "Stop until next login" : "Stop bar", style)
        button.actionBlock = stop
        let width: CGFloat = login ? 157 : 88
        add(button, w - 16 - width, bounds.height - 48, width, 30)
        add(style.label(login ? "Starts at login" : "Current login only", 12, tint: style.muted),
            18, bounds.height - 41, w - 48 - width, 18)
    }

    package func refresh(outline: OutlineMode) {
        outlineButton?.apply(on: outline == .on)
    }

    package func refresh(bank: Bank, native: Bool?, displays: Int, readings: Int,
                         total: Int = Module.allCases.count, policy: String) {
        let source = Bank.source(native: native, usable: bank.canNavigate)
        let summary = "\(source)  ·  \(displays) display\(displays == 1 ? "" : "s")  ·  \(readings)/\(total) readings"
        let workspace = bank.canNavigate && native == true
            ? (bank.occupancyFresh ? "Workspace counts current" : "Counts unavailable")
            : "Workspace data stale"
        let health = workspace + "  ·  " + policy
        if summaryLine.stringValue != summary { summaryLine.stringValue = summary }
        if healthLine.stringValue != health { healthLine.stringValue = health }
    }

    required init?(coder: NSCoder) { nil }
    override public var isFlipped: Bool { true }

    override public func draw(_ dirtyRect: NSRect) {
        palette.drawPanel(bounds)
        palette.track.setFill()
        for y in [87, bounds.height - 63] {
            NSRect(x: 16, y: y, width: bounds.width - 32, height: 1).fill()
        }
    }
}
