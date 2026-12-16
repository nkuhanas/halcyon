import AppKit
import NativeBar

@MainActor
enum Palette {
    static func color(_ code: UInt32) -> NSColor {
        func channel(_ shift: Int) -> CGFloat { CGFloat(code >> shift & 255) / 255 }
        return NSColor(srgbRed: channel(16), green: channel(8), blue: channel(0), alpha: 1)
    }

    static let surface = color(Ink.base)
    static let track = color(0x36384c)
    static let muted = color(Ink.subtle)
    static let text = color(Ink.text)
    static let accent = color(Ink.lavender)

    static func label(_ title: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular,
                      tint: NSColor = text, numbers: Bool = false) -> NSTextField {
        let item = NSTextField(labelWithString: title)
        item.font = numbers ? .monospacedDigitSystemFont(ofSize: size, weight: weight)
                            : .systemFont(ofSize: size, weight: weight)
        item.textColor = tint
        item.lineBreakMode = .byTruncatingTail
        item.maximumNumberOfLines = 1
        return item
    }

    static func symbol(_ name: String, size: CGFloat) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .medium))
    }
}

@MainActor
final class PanelButton: NSButton {
    private let fill, ink: NSColor
    var trackingChanged: ((Bool) -> Void)?
    var actionBlock: (() -> Void)?
    private var inside = false
    private var region: NSTrackingArea?

    init(_ text: String, fill: NSColor = Palette.track, ink: NSColor = Palette.text) {
        self.fill = fill
        self.ink = ink
        super.init(frame: .zero)
        title = text
        setButtonType(.momentaryPushIn)
        isBordered = false
        refusesFirstResponder = true
        target = self
        action = #selector(clicked)
        font = NSFont.systemFont(ofSize: 12, weight: .medium)
    }

    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        guard event.clickCount == 1 else { return }
        trackingChanged?(true)
        defer { trackingChanged?(false) }
        super.mouseDown(with: event)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let region { removeTrackingArea(region) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        region = area
        addTrackingArea(area)
    }
    override func mouseEntered(with event: NSEvent) { inside = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { inside = false; needsDisplay = true }
    @objc private func clicked() { if isEnabled { actionBlock?() } }

    override func draw(_ dirtyRect: NSRect) {
        let background = inside && isEnabled ? fill.blended(withFraction: 0.13, of: ink) ?? fill : fill
        background.withAlphaComponent(isEnabled ? (isHighlighted ? 0.55 : 1) : 0.42).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
        let style: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: 12), .foregroundColor: isEnabled ? ink : Palette.muted
        ]
        let label = NSAttributedString(string: title, attributes: style)
        let size = label.size()
        label.draw(at: CGPoint(x: round((bounds.width - size.width) * 0.5),
                               y: round((bounds.height - size.height) * 0.5)))
    }
}

// AppKit may prepare an entire extra page (and its layers) during
// momentum scrolling. Limit cell preparation to one look-ahead row.
@MainActor
final class FootprintTable: NSTableView {
    override func prepareContent(in rect: NSRect) {
        let padded = visibleRect.insetBy(dx: 0, dy: -rowHeight).intersection(bounds)
        super.prepareContent(in: padded.isEmpty ? visibleRect : padded)
    }
}

// Recycle just the visible rows. Each button captures a process lifetime,
// never the row index. Hold the ordering steady throughout a mouse press.
@MainActor
final class FootprintCell: NSTableCellView {
    private let badge = NSImageView()
    private let name = Palette.label("", 13, .medium)
    private let pid = Palette.label("", 11, tint: Palette.muted, numbers: true)
    private let amount = Palette.label("", 12.5, .medium, numbers: true)
    private let action = PanelButton("End…")
    private let lock = NSImageView()
    private var fraction: CGFloat = 0
    private var protected = false
    private var shown: MemoryRow?
    private static let readOnly = Palette.symbol("gearshape.fill", size: 18)
    private static let program = Palette.symbol("terminal.fill", size: 18)

    override init(frame: NSRect) {
        super.init(frame: frame)
        // A cell repaints together. Avoid one backing surface per label.
        canDrawSubviewsIntoLayer = true
        for item in [badge, name, pid, amount, action, lock] { addSubview(item) }
        badge.imageScaling = .scaleProportionallyUpOrDown
        badge.contentTintColor = Palette.muted
        amount.alignment = .right
        lock.image = Palette.symbol("lock.fill", size: 12)
        lock.contentTintColor = Palette.muted
        lock.toolTip = "System or protected process"
        lock.setAccessibilityLabel("Protected")
    }
    required init?(coder: NSCoder) { nil }

    func allowReview(_ allowed: Bool) { action.isEnabled = allowed }

    func configure(_ row: MemoryRow, peak: UInt64, icon: NSImage?, parent: MemoryCard) {
        let ratio = CGFloat(row.footprint) / CGFloat(max(peak, 1))
        if let prior = shown, row.id == prior.id && row.controllable == prior.controllable {
            if prior.footprint != row.footprint {
                let next = row.size
                if amount.stringValue != next { amount.stringValue = next }
            }
            if (fraction * 82).rounded() != (ratio * 82).rounded() { needsDisplay = true }
            fraction = ratio
            shown = row
            return
        }
        shown = row
        name.stringValue = row.id.name
        name.toolTip = row.id.name
        pid.stringValue = "PID \(row.id.pid)"
        amount.stringValue = row.size
        protected = !row.controllable
        action.isHidden = protected
        lock.isHidden = !protected
        action.setAccessibilityLabel("End \(row.id.name), PID \(row.id.pid)")
        action.toolTip = "Review quit and force quit options"
        action.actionBlock = { [weak parent, id = row.id] in parent?.review(id) }
        action.trackingChanged = { [weak parent] in parent?.tracking = $0 }
        badge.image = icon ?? (protected ? Self.readOnly : Self.program)
        badge.contentTintColor = icon == nil ? (protected ? Palette.muted : Palette.accent) : nil
        fraction = ratio
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width, mid = bounds.midY
        badge.frame = CGRect(x: 18, y: mid - 13, width: 26, height: 26)
        name.frame = CGRect(x: 55, y: mid - 17, width: max(0, w - 252), height: 18)
        pid.frame = CGRect(x: 55, y: mid + 1, width: max(0, w - 252), height: 15)
        amount.frame = CGRect(x: w - 185, y: mid - 13, width: 94, height: 17)
        action.frame = CGRect(x: w - 72, y: mid - 12, width: 54, height: 25)
        lock.frame = action.frame
    }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let line = NSRect(x: 17, y: bounds.maxY - 1, width: max(0, bounds.width - 34), height: 1)
        Palette.track.withAlphaComponent(0.55).setFill()
        line.fill()
        var track = CGRect(x: bounds.width - 173, y: bounds.midY + 8, width: 82, height: 3)
        Palette.track.setFill()
        NSBezierPath(roundedRect: track, xRadius: 1.5, yRadius: 1.5).fill()
        track.size.width = min(82, max(2, (82 * fraction).rounded()))
        track.origin.x = bounds.width - 91 - track.width
        (protected ? Palette.muted : Palette.accent).setFill()
        NSBezierPath(roundedRect: track, xRadius: 1.5, yRadius: 1.5).fill()
    }
}
