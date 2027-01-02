import AppKit
import HalcyonAppearance
import HalcyonUI
import SuiteModel

/// Status, the two actions, the microphone and its level. The clip length belongs to Settings.
@MainActor package final class ClipCard: NSView {
    package enum Action: Equatable { case save, toggle, mic, settings, level(Int) }
    package static let size = CGSize(width: 366, height: 198)
    package let display: UInt32
    private let style: PanelPalette
    private let status, detail, percent: NSTextField
    private let save, toggle, mic: PanelButton
    private let level: PanelSlider

    package init(theme: DesktopTheme, display: UInt32, request: @escaping (Action) -> Void, close: @escaping () -> Void) {
        let palette = PanelPalette(theme)
        style = palette
        self.display = display
        status = palette.label("", 16, .semibold)
        detail = palette.label("", 12.5, tint: palette.muted, numbers: true)
        save = PanelButton("Save clip", palette)
        toggle = PanelButton("", palette)
        mic = PanelButton("", palette)
        level = PanelSlider("Microphone level in clips", palette, to: Double(ClipMicLevel.maximum))
        percent = palette.label("", 12.5, tint: palette.muted, numbers: true)
        percent.alignment = .right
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
        mic.actionBlock = { request(.mic) }
        settings.actionBlock = { request(.settings) }
        for (n, button) in [save, toggle, mic, settings].enumerated() {
            add(button, x: 17 + CGFloat(n) * 85, y: 114, w: 77, h: 31)
        }
        // Steps of five, so 100 is easy to find again.
        level.onChange = { request(.level(Int(($0 / 5).rounded()) * 5)) }
        add(palette.label("Mic level", 12.5), y: 161, w: 68)
        add(level, x: 87, y: 158, w: 212, h: 24)
        add(percent, x: 303, y: 161, w: 46)
    }

    package func refresh(_ state: ClipState?, length: Int, mic wanted: Bool, level loudness: Int) {
        status.stringValue = ClipState.title(state)
        detail.stringValue = state?.detail ?? "Keeps the last \(ClipState.span(length)) in memory until you save."
        save.isEnabled = state.map { !$0.paused } ?? false
        toggle.title = state == nil ? "Turn on" : "Turn off"
        toggle.needsDisplay = true
        mic.title = wanted ? "Mute mic" : "Add mic"
        mic.setAccessibilityLabel(wanted ? "Leave the microphone out of clips" : "Include the microphone in clips")
        mic.needsDisplay = true
        level.isEnabled = wanted
        level.integerValue = loudness
        level.setAccessibilityValueDescription("\(loudness) percent")
        percent.stringValue = "\(loudness)%"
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
