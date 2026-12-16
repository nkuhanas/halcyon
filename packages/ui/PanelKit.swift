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
        muted = Self.color(colors.subtle)
        text = Self.color(colors.text)
        accent = Self.color(colors.lavender)
        negative = Self.color(colors.red)
        destructive = Self.color(colors.dangerFill)
    }

    package func drawPanel(_ bounds: CGRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 14, yRadius: 14)
        surface.setFill()
        shape.fill()
        track.setStroke()
        shape.stroke()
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
    private var fill, ink, muted: NSColor
    package var trackingChanged: ((Bool) -> Void)?
    package var actionBlock: (() -> Void)?
    private(set) var inside = false
    private var region: NSTrackingArea?

    package init(_ text: String, _ palette: PanelPalette, fill: NSColor? = nil, ink: NSColor? = nil) {
        self.fill = fill ?? palette.track
        self.ink = ink ?? palette.text
        muted = palette.muted
        super.init(frame: .zero)
        title = text
        setButtonType(.momentaryPushIn)
        isBordered = false
        refusesFirstResponder = true
        target = self
        action = #selector(clicked)
        font = NSFont.systemFont(ofSize: 12, weight: .medium)
    }

    package func apply(_ palette: PanelPalette, fill: NSColor? = nil, ink: NSColor? = nil) {
        self.fill = fill ?? palette.track
        self.ink = ink ?? palette.text
        muted = palette.muted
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
        let background = inside && isEnabled ? fill.blended(withFraction: 0.13, of: ink) ?? fill : fill
        background.withAlphaComponent(isEnabled ? (isHighlighted ? 0.55 : 1) : 0.42).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
        let style: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: 12), .foregroundColor: isEnabled ? ink : muted
        ]
        let label = NSAttributedString(string: title, attributes: style)
        let size = label.size()
        label.draw(at: CGPoint(x: round((bounds.width - size.width) * 0.5),
                               y: round((bounds.height - size.height) * 0.5)))
    }
}

extension PanelPalette {
    package func themeRow(_ option: DesktopTheme) -> PanelButton { ThemeRow(option, palette: self) }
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
        setAccessibilityHelp("Apply to all Halcyon apps and remember at login")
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
        if inside || isHighlighted {
            Paint.fill(bounds, style.track.withAlphaComponent(isHighlighted ? 0.9 : 0.5), radius: 7)
        }
        let track = CGRect(x: bounds.maxX - 36, y: bounds.midY - 8, width: 30, height: 16)
        let tint = on ? NSColor.ink(style.theme.colors.visible) : style.track
        Paint.fill(track, tint, radius: 8)
        let x = on ? track.maxX - 14 : track.minX + 2
        Paint.fill(CGRect(x: x, y: track.minY + 2, width: 12, height: 12),
                   on ? style.surface : style.muted, radius: 6)
        Paint.text(title, CGRect(x: 3, y: 0, width: track.minX - 12, height: bounds.height),
                   12, on ? style.text : style.muted, weight: .medium, align: .right)
    }
}
