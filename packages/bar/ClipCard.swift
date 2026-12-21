import AppKit
import HalcyonAppearance
import HalcyonUI
import SuiteModel

/// Status and the two actions. The clip length belongs to Settings.
@MainActor package final class ClipCard: NSView {
    package enum Action { case save, toggle, settings }
    package static let size = CGSize(width: 366, height: 162)
    package let display: UInt32
    private let style: PanelPalette
    private let status, detail: NSTextField
    private let save, toggle: PanelButton

    package init(theme: DesktopTheme, display: UInt32, request: @escaping (Action) -> Void, close: @escaping () -> Void) {
        let palette = PanelPalette(theme)
        style = palette
        self.display = display
        status = palette.label("", 16, .semibold)
        detail = palette.label("", 12.5, tint: palette.muted, numbers: true)
        save = PanelButton("Save clip", palette)
        toggle = PanelButton("", palette)
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        appearance = palette.appearance
        func add(_ view: NSView, x: CGFloat = 17, y: CGFloat, w: CGFloat = 332, h: CGFloat = 19) {
            view.frame = CGRect(x: x, y: y, width: w, height: h)
            addSubview(view)
        }
        let dismiss = PanelButton("✕", palette), settings = PanelButton("Length…", palette)
        dismiss.actionBlock = close
        dismiss.setAccessibilityLabel("Close Clipping")
        settings.setAccessibilityLabel("Change clip length in Settings")
        add(dismiss, x: 327, y: 5, w: 28, h: 26)
        add(status, y: 48, h: 22)
        add(detail, y: 73)
        save.actionBlock = { request(.save) }
        toggle.actionBlock = { request(.toggle) }
        settings.actionBlock = { request(.settings) }
        add(save, y: 114, w: 104, h: 31)
        add(toggle, x: 131, y: 114, w: 104, h: 31)
        add(settings, x: 245, y: 114, w: 104, h: 31)
    }

    package func refresh(_ state: ClipState?, length: Int) {
        status.stringValue = ClipState.title(state)
        detail.stringValue = state?.detail ?? "Keeps the last \(ClipState.span(length)) in memory until you save."
        save.isEnabled = state.map { !$0.paused } ?? false
        toggle.title = state == nil ? "Turn on" : "Turn off"
        toggle.needsDisplay = true
    }

    required init?(coder: NSCoder) { nil }
    override public var isFlipped: Bool { true }
    override public func draw(_ dirtyRect: NSRect) {
        style.drawPanel(bounds)
        style.band(bounds, title: "Clipping", icon: "record.circle", reserve: 48)
        style.line.withAlphaComponent(0.72).setFill()
        NSRect(x: 16, y: 102, width: bounds.width - 32, height: 1).fill()
    }
}
