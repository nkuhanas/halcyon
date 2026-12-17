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
        CGSize(width: 400, height: 231 + CGFloat(DesktopTheme.allCases.count) * 44)
    }

    package init(theme: DesktopTheme, summary: String = "", workspace: String = "", policy: String = "", login: Bool,
                 displayID: UInt32? = nil, activity: (() -> Void)? = nil,
                 outline: OutlineMode = .standard, setOutline: ((OutlineMode) -> Void)? = nil,
                 openSettings: (() -> Void)? = nil,
                 choose: @escaping (DesktopTheme) -> Void, stop: @escaping () -> Void, close: @escaping () -> Void) {
        let style = PanelPalette(theme)
        palette = style
        self.displayID = displayID
        summaryLine = style.label(summary, 12.5, tint: style.muted)
        healthLine = style.label(workspace + "  ·  " + policy, 12.5, tint: style.muted)
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        appearance = style.appearance

        func add(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            view.frame = CGRect(x: x, y: y, width: w, height: h)
            addSubview(view)
        }
        let w = bounds.width
        if let activity {
            let history = PanelButton("Activity", style)
            history.actionBlock = activity
            history.setAccessibilityLabel("Show Halcyon activity")
            history.toolTip = "Right-click the clock to open activity directly"
            add(history, w - 125, 5, 77, 26)
        }
        add(summaryLine, 17, 47, w - 34, 18)
        add(healthLine, 17, 66, w - 34, 18)
        let dismiss = PanelButton("✕", style)
        dismiss.actionBlock = close
        dismiss.setAccessibilityLabel("Close bar settings")
        add(dismiss, w - 39, 5, 28, 26)

        add(style.label("Theme", 13, .semibold), 17, 103, 114, 19)
        let profile = style.label("Current profile", 12, .medium, tint: style.muted)
        profile.alignment = .right
        add(profile, w - 177, 103, 160, 19)
        if let setOutline {
            let control = PanelSwitch("Focus outline", style, on: outline == .on)
            control.toolTip = "Outline the focused window in this profile"
            control.actionBlock = { [weak control] in
                guard let control else { return }
                setOutline(control.on ? .off : .on)
            }
            outlineButton = control
            add(control, 17, bounds.height - 92, w - 34, 30)
        }
        for (index, option) in DesktopTheme.allCases.enumerated() {
            let row = style.themeRow(option)
            row.actionBlock = { choose(option) }
            add(row, 36, 131 + 44 * CGFloat(index), w - 53, 33)
            if option == theme {
                let marker = SelectorView(theme: theme, direction: .right, size: 24)
                marker.point(at: CGPoint(x: 20, y: row.frame.midY - 1), theme: theme)
                addSubview(marker)
            }
        }

        let button = PanelButton(login ? "Stop until next login" : "Stop bar", style)
        button.actionBlock = stop
        let width: CGFloat = login ? 157 : 88
        add(button, w - 17 - width, bounds.height - 42, width, 29)
        if let openSettings {
            let settings = PanelButton("Halcyon Settings…", style)
            settings.actionBlock = openSettings
            add(settings, 17, bounds.height - 42, 151, 29)
        } else {
            add(style.label(login ? "Starts at login" : "Current login only", 12, tint: style.muted),
                17, bounds.height - 37, w - 48 - width, 18)
        }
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
        palette.band(bounds, title: "Appearance", icon: "circle.lefthalf.filled", reserve: 130)
        palette.line.withAlphaComponent(0.72).setFill()
        for y in [93, bounds.height - 102, bounds.height - 53] {
            NSRect(x: 16, y: y, width: bounds.width - 32, height: 1).fill()
        }
    }
}
