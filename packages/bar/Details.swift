import AppKit
import HalcyonAppearance

/// A clock popover has no access to preferences, the session or the desktop.
/// The owner wires the three explicit actions. Fixtures use in-memory callbacks.
@MainActor
package final class BarDetails: NSView {
    private let palette: PanelPalette
    private let summaryLine, healthLine: NSTextField
    package let displayID: UInt32?

    package static var size: CGSize {
        CGSize(width: 354, height: 193 + CGFloat(DesktopTheme.allCases.count) * 43)
    }

    package init(theme: DesktopTheme, summary: String = "", workspace: String = "", policy: String = "", login: Bool,
                 displayID: UInt32? = nil,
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
        add(style.label("Halcyon", 18, .semibold), 18, 13, w - 85, 24)
        add(summaryLine, 18, 41, w - 36, 17)
        add(healthLine, 18, 60, w - 36, 17)
        let dismiss = PanelButton("✕", style)
        dismiss.actionBlock = close
        dismiss.setAccessibilityLabel("Close bar settings")
        add(dismiss, w - 44, 15, 26, 25)

        add(style.label("THEME", 10.5, .semibold, tint: style.accent), 18, 98, w - 36, 16)
        for (index, option) in DesktopTheme.allCases.enumerated() {
            let row = ThemeRow(option, palette: style)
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
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 14, yRadius: 14)
        palette.surface.setFill()
        shape.fill()
        palette.track.setStroke()
        shape.stroke()
        palette.track.setFill()
        for y in [87, bounds.height - 63] {
            NSRect(x: 16, y: y, width: bounds.width - 32, height: 1).fill()
        }
    }
}

@MainActor
private final class ThemeRow: PanelButton {
    private let active: Bool
    private let palette: PanelPalette
    private let swatches: [NSColor]

    init(_ theme: DesktopTheme, palette: PanelPalette) {
        self.palette = palette
        active = theme == palette.theme
        let c = theme.colors
        swatches = [c.blue, c.green, c.yellow, c.red].map { PanelPalette.color($0) }
        super.init(theme.name, palette)
        setAccessibilityLabel(theme.name + (active ? ", selected" : ""))
        setAccessibilityHelp("Apply to all Halcyon bars and remember at login")
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9)
        let tint = active ? palette.accent : palette.track
        let alpha: CGFloat = active ? (inside ? 0.2 : 0.12) : (inside ? 0.85 : 0.46)
        tint.withAlphaComponent(isHighlighted ? 0.3 : alpha).setFill()
        shape.fill()
        if active {
            palette.accent.withAlphaComponent(0.72).setStroke()
            shape.stroke()
        }
        let name = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: active ? palette.accent : palette.text
        ])
        name.draw(at: NSPoint(x: 13, y: round((bounds.height - name.size().height) / 2)))
        for (index, tint) in swatches.enumerated() {
            tint.setFill()
            NSBezierPath(ovalIn: NSRect(x: bounds.width - 111 + CGFloat(index) * 17,
                                        y: bounds.midY - 5.5, width: 11, height: 11)).fill()
        }
        if active {
            let mark = NSBezierPath()
            mark.move(to: CGPoint(x: bounds.width - 27, y: bounds.midY))
            mark.line(to: CGPoint(x: bounds.width - 23, y: bounds.midY + 4))
            mark.line(to: CGPoint(x: bounds.width - 16, y: bounds.midY - 4))
            mark.lineWidth = 2
            mark.lineCapStyle = .round
            mark.lineJoinStyle = .round
            palette.accent.setStroke()
            mark.stroke()
        }
    }
}
