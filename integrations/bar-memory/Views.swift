import AppKit
import HalcyonUI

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
    private var palette: PanelPalette
    private let badge = NSImageView()
    private lazy var name = palette.label("", 13, .medium)
    private lazy var pid = palette.label("", 11, tint: palette.muted, numbers: true)
    private lazy var amount = palette.label("", 12.5, .medium, numbers: true)
    private lazy var action = PanelButton("End…", palette)
    private let lock = NSImageView()
    private var fraction: CGFloat = 0
    private var protected = false
    private var shown: MemoryRow?
    private static let readOnly = PanelPalette.symbol("gearshape.fill", size: 18)
    private static let program = PanelPalette.symbol("terminal.fill", size: 18)

    init(palette: PanelPalette) {
        self.palette = palette
        super.init(frame: .zero)
        // A cell repaints together. Avoid one backing surface per label.
        canDrawSubviewsIntoLayer = true
        for item in [badge, name, pid, amount, action, lock] { addSubview(item) }
        badge.imageScaling = .scaleProportionallyUpOrDown
        badge.contentTintColor = palette.muted
        amount.alignment = .right
        lock.image = PanelPalette.symbol("lock.fill", size: 12)
        lock.contentTintColor = palette.muted
        lock.toolTip = "System or protected process"
        lock.setAccessibilityLabel("Protected")
    }
    required init?(coder: NSCoder) { nil }

    func apply(_ next: PanelPalette) {
        guard next.theme != palette.theme else { return }
        palette = next
        name.textColor = next.text
        pid.textColor = next.muted
        amount.textColor = next.text
        lock.contentTintColor = next.muted
        if badge.contentTintColor != nil { badge.contentTintColor = protected ? next.muted : next.accent }
        action.apply(next)
        needsDisplay = true
    }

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
        badge.contentTintColor = icon == nil ? (protected ? palette.muted : palette.accent) : nil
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
        palette.track.withAlphaComponent(0.55).setFill()
        line.fill()
        var track = CGRect(x: bounds.width - 173, y: bounds.midY + 8, width: 82, height: 3)
        palette.track.setFill()
        NSBezierPath(roundedRect: track, xRadius: 1.5, yRadius: 1.5).fill()
        track.size.width = min(82, max(2, (82 * fraction).rounded()))
        track.origin.x = bounds.width - 91 - track.width
        (protected ? palette.muted : palette.accent).setFill()
        NSBezierPath(roundedRect: track, xRadius: 1.5, yRadius: 1.5).fill()
    }
}
