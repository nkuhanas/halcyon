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
