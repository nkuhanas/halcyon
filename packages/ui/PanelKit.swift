import AppKit
import HalcyonAppearance

@MainActor
package struct PanelPalette {
    package static func color(_ code: UInt32) -> NSColor {
        func channel(_ shift: Int) -> CGFloat { CGFloat(code >> shift & 255) / 255 }
        return NSColor(srgbRed: channel(16), green: channel(8), blue: channel(0), alpha: 1)
    }

    package let theme: DesktopTheme
    package let surface, track, muted, text, accent, negative, destructive: NSColor

    package init(_ theme: DesktopTheme = .standard) {
        self.theme = theme
        let colors = theme.colors
        surface = Self.color(colors.base)
        track = Self.color(colors.track)
        muted = Self.color(theme.rooftops.quiet)
        text = Self.color(colors.text)
        accent = Self.color(colors.lavender)
        negative = Self.color(colors.red)
        destructive = Self.color(colors.dangerFill)
    }

    package func label(_ title: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular,
                      tint: NSColor? = nil, numbers: Bool = false) -> NSTextField {
        let item = NSTextField(labelWithString: title)
        item.font = numbers ? .monospacedDigitSystemFont(ofSize: size, weight: weight)
                            : .systemFont(ofSize: size, weight: weight)
        item.textColor = tint ?? text
        item.lineBreakMode = .byTruncatingTail
        item.maximumNumberOfLines = 1
        return item
    }

    package static func symbol(_ name: String, size: CGFloat) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .medium))
    }
}

@MainActor
package class PanelButton: NSButton {
    private var palette: PanelPalette
    private var role: ControlFace
    override public var isFlipped: Bool { true }
    package var trackingChanged: ((Bool) -> Void)?
    package var actionBlock: (() -> Void)?
    package var symbol: String? { didSet { if symbol != oldValue { needsDisplay = true } } }
    package var swatch: NSColor?
    private(set) var inside = false
    private var region: NSTrackingArea?

    package init(_ text: String, _ palette: PanelPalette, role: ControlFace = .utility) {
        self.palette = palette
        self.role = role
        super.init(frame: .zero)
        title = text
        setButtonType(.momentaryPushIn)
        isBordered = false
        refusesFirstResponder = true
        target = self
        action = #selector(clicked)
        font = NSFont.systemFont(ofSize: 12, weight: .medium)
    }

    package func apply(_ palette: PanelPalette, role: ControlFace? = nil) {
        self.palette = palette
        if let role { self.role = role }
        needsDisplay = true
    }

    required init?(coder: NSCoder) { nil }
    override public func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override public func mouseDown(with event: NSEvent) {
        guard event.clickCount == 1 else { return }
        trackingChanged?(true)
        defer { trackingChanged?(false) }
        super.mouseDown(with: event)
    }
    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let region { removeTrackingArea(region) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        region = area
        addTrackingArea(area)
    }
    override public func mouseEntered(with event: NSEvent) { inside = true; needsDisplay = true }
    override public func mouseExited(with event: NSEvent) { inside = false; needsDisplay = true }
    @objc private func clicked() { if isEnabled { actionBlock?() } }

    override public func draw(_ dirtyRect: NSRect) {
        let (box, ink) = palette.face(bounds, role, hover: inside, pressed: isHighlighted, enabled: isEnabled)
        if let swatch {
            let dot = CGRect(x: box.midX - 6, y: box.midY - 6, width: 12, height: 12)
            Paint.fill(dot.insetBy(dx: -1, dy: -1), ink, radius: 7)
            Paint.fill(dot, swatch, radius: 6)
        } else if let symbol {
            Paint.icon(symbol, CGRect(x: box.midX - 8, y: box.midY - 7, width: 16, height: 14), ink)
        } else if title == "✕" {
            Paint.icon("xmark", CGRect(x: box.midX - 5, y: box.midY - 5, width: 10, height: 10), ink)
        } else {
            Paint.text(title, box.insetBy(dx: 2, dy: 0), font?.pointSize ?? 12, ink, weight: .semibold, align: .center)
        }
    }
}

extension PanelPalette {
    package func themeRow(_ option: DesktopTheme) -> PanelButton { ThemeRow(option, palette: self) }
}

@MainActor
private final class ThemeRow: PanelButton {
    private let active: Bool
    private let style: PanelPalette
    private let swatches: [NSColor]

    init(_ theme: DesktopTheme, palette: PanelPalette) {
        self.style = palette
        active = theme == palette.theme
        let c = theme.colors
        swatches = [c.blue, c.green, c.yellow, c.red].map { PanelPalette.color($0) }
        super.init(theme.name, palette)
        setAccessibilityLabel(theme.name + (active ? ", selected" : ""))
        setAccessibilityHelp("Apply to all Halcyon apps and remember at login")
    }

    required init?(coder: NSCoder) { nil }
    override func draw(_ dirtyRect: NSRect) {
        let (box, ink) = style.face(bounds, active ? .selected : .choice, hover: inside, pressed: isHighlighted)
        ink.setFill()
        CGRect(x: 13, y: box.midY - 3.5, width: 7, height: 7).fill()
        Paint.text(title, CGRect(x: 30, y: box.minY, width: box.width - 122, height: box.height),
                   13.5, ink, weight: active ? .semibold : .medium)
        let bar = CGRect(x: box.maxX - 81, y: box.midY - 7, width: 67, height: 14)
        ink.withAlphaComponent(0.6).setFill()
        bar.fill()
        for (index, tint) in swatches.enumerated() {
            tint.setFill()
            CGRect(x: bar.minX + 1 + CGFloat(index) * 16, y: bar.minY + 1, width: 16.5, height: 12).fill()
        }
    }
}

/// The indicator and text share one release target. A failed save must
/// leave the current appearance and accessibility state untouched.
@MainActor
package final class PanelSwitch: PanelButton {
    private let style: PanelPalette
    package private(set) var on: Bool

    package init(_ title: String, _ appearance: PanelPalette, on: Bool) {
        self.style = appearance
        self.on = on
        super.init(title, appearance)
        setAccessibilityRole(.checkBox)
        setAccessibilityLabel(title)
        apply(on: on)
    }

    required package init?(coder: NSCoder) { nil }

    package func apply(on: Bool) {
        self.on = on
        setAccessibilityValue(on ? 1 : 0)
        needsDisplay = true
    }

    override package func draw(_ dirtyRect: NSRect) {
        let button = CGRect(x: bounds.maxX - 75, y: 0, width: 75, height: bounds.height)
        let (box, ink) = style.face(button, on ? .selected : .choice, hover: inside, pressed: isHighlighted)
        Paint.icon(on ? "checkmark" : "minus", CGRect(x: box.minX + 12, y: box.midY - 6, width: 12, height: 12), ink)
        Paint.text(on ? "On" : "Off", box.divided(atDistance: 15, from: .minXEdge).remainder,
                   12, ink, weight: .semibold, align: .center)
        Paint.text(title, CGRect(x: bounds.minX, y: 0, width: button.minX - 8, height: bounds.height),
                   13, style.text, weight: .medium)
    }
}

/// A native slider in the suite's colors. Every change calls `onChange`, also during a drag.
@MainActor
package final class PanelSlider: NSSlider {
    private final class Cell: NSSliderCell {
        var palette = PanelPalette()
        override func drawBar(inside rect: NSRect, flipped: Bool) {
            // The native knob is wider than the one drawn here. End the line where this one stops.
            let knob = knobRect(flipped: flipped), spare = max(0, knob.width / 2 - 4)
            let line = CGRect(x: rect.minX + spare, y: rect.midY - 2, width: rect.width - 2 * spare, height: 4)
            Paint.fill(line, palette.track, radius: 2)
            let filled = CGRect(x: line.minX, y: line.minY, width: max(0, knob.midX - line.minX), height: 4)
            Paint.fill(filled, isEnabled ? palette.accent : palette.muted, radius: 2)
        }
        override func drawKnob(_ knobRect: NSRect) {
            Paint.fill(CGRect(x: knobRect.midX - 4, y: knobRect.midY - 7, width: 8, height: 14),
                       isEnabled ? palette.text : palette.muted, radius: 2)
        }
    }
    package var onChange: ((Double) -> Void)?

    package init(_ name: String, _ palette: PanelPalette, to maximum: Double) {
        super.init(frame: .zero)
        let cell = Cell()
        cell.isContinuous = true
        self.cell = cell
        maxValue = maximum
        // Keys stay with the view that owns the shortcuts.
        refusesFirstResponder = true
        target = self
        action = #selector(moved)
        setAccessibilityLabel(name)
        apply(palette)
    }
    required init?(coder: NSCoder) { nil }

    package func apply(_ palette: PanelPalette) {
        (cell as? Cell)?.palette = palette
        needsDisplay = true
    }
    override public func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    @objc private func moved() { onChange?(doubleValue) }
}
