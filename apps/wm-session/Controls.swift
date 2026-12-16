import AppKit
import HalcyonAppearance
import OwnerDesktop

private extension NSColor {
    convenience init(wm color: UInt32) {
        self.init(srgbRed: CGFloat(color >> 16 & 255) / 255, green: CGFloat(color >> 8 & 255) / 255,
                  blue: CGFloat(color & 255) / 255, alpha: 1)
    }
}

@MainActor private final class TrialPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    init(frame: CGRect, content: NSView, rail: Bool) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
        collectionBehavior = [.stationary, .ignoresCycle, .fullScreenNone]
        hidesOnDeactivate = false
        isMovable = false
        isRestorable = false
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        isOpaque = false
        hasShadow = !rail
        backgroundColor = .clear
        animationBehavior = .none
        contentView = content
        setFrame(frame, display: false)
        orderFrontRegardless()
    }
}

@MainActor private final class TrialView: NSView {
    private let slots: [Int]
    private let colors = DesktopTheme.selected.colors
    private let click: (Int?) -> Void
    private let rail: Bool
    private var state: RailState?
    private var remaining = 0
    private var pressed: (Int, UInt64)?

    init(_ size: CGSize, rail: Bool, slots: [Int], click: @escaping (Int?) -> Void) {
        self.slots = slots
        self.click = click
        self.rail = rail
        super.init(frame: CGRect(origin: .zero, size: size))
        setAccessibilityElement(true)
        setAccessibilityRole(slots.isEmpty ? .button : .group)
        toolTip = slots.isEmpty ? "End this trial and give control back to AeroSpace" : "Halcyon workspaces"
    }
    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func update(_ next: RailState?, remaining: Int) {
        guard next != state || (slots.isEmpty && remaining != self.remaining) else { return }
        state = next
        self.remaining = remaining
        needsDisplay = true
        if slots.isEmpty {
            setAccessibilityLabel("Restore AeroSpace · \(remaining) seconds left")
        } else {
            setAccessibilityLabel("Workspace \(next?.selected ?? 0) · Halcyon trial")
        }
    }

    private func box(_ index: Int) -> CGRect {
        let step = (bounds.width - 4) / CGFloat(slots.count)
        return CGRect(x: 3 + step * CGFloat(index), y: 7, width: step - 2, height: 20)
    }
    private func index(_ event: NSEvent) -> Int? {
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { return nil }
        if slots.isEmpty { return 0 }
        return slots.indices.first { box($0).insetBy(dx: -1, dy: -7).contains(point) }
    }
    override func mouseDown(with event: NSEvent) {
        pressed = index(event).map { ($0, state?.revision ?? 0) }
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        defer { pressed = nil; needsDisplay = true }
        guard let (i, revision) = pressed, index(event) == i else { return }
        if slots.isEmpty { click(nil) }
        else if revision == state?.revision { click(slots[i]) }
    }
    override func scrollWheel(with event: NSEvent) {
        // Never forward wheel input to the paused workspace controller.
    }

    override func draw(_ dirtyRect: CGRect) {
        func pill(_ box: CGRect, _ color: UInt32, radius: CGFloat = 7) {
            NSColor(wm: color).setFill()
            NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius).fill()
        }
        func text(_ s: String, _ box: CGRect, _ color: UInt32, size: CGFloat = 13) {
            let attr: [NSAttributedString.Key: Any] = [
                .foregroundColor: NSColor(wm: color), .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold),
            ]
            let label = s as NSString
            let extent = label.size(withAttributes: attr)
            label.draw(at: CGPoint(x: (box.midX - extent.width / 2).rounded(),
                                   y: (box.midY - extent.height / 2).rounded()), withAttributes: attr)
        }
        pill(bounds, colors.base, radius: rail ? 0 : 12)
        if !slots.isEmpty {
            pill(bounds.insetBy(dx: 0, dy: 5), colors.crust, radius: 9)
            for i in slots.indices {
                let n = slots[i], tile = box(i)
                if n == state?.selected || i == pressed?.0 {
                    pill(tile, colors.blue)
                    text(String(n), tile, colors.crust)
                } else if state?.visible.contains(n) == true {
                    pill(tile, colors.green)
                    text(String(n), tile, colors.crust)
                } else {
                    let busy = state?.occupied.contains(n) == true
                    if busy { pill(tile, colors.occupied) }
                    text(String(n), tile, busy ? colors.lavender : colors.dim)
                }
            }
        } else if rail {
            text("WM test  ·  \(remaining)s   /   Restore", bounds, colors.green, size: 12)
        } else {
            let button = CGRect(x: bounds.width - 146, y: 5, width: 141, height: bounds.height - 10)
            pill(button, pressed == nil ? colors.blue : colors.green)
            text("Restore AeroSpace", button, colors.crust)
            let left = CGRect(x: 4, y: 0, width: button.minX - 8, height: bounds.height)
            text("\(state?.status ?? "Halcyon")  ·  \(remaining)s", left, colors.text)
        }
    }
}

@MainActor final class Controls {
    private var panels: [TrialPanel] = []
    private var views: [TrialView] = []
    private let displays: DisplayCut
    private let kind: TrialKind
    private let onClick: (Int?) -> Void
    private var anchors: [UInt64: BarAnchor] = [:]
    private(set) var state: RailState?
    var stream = false
    private var presentation: RailState? {
        var next = state
        if stream { next?.status = "Moonlight" }
        return next
    }

    init(_ displays: DisplayCut, kind: TrialKind, onClick: @escaping (Int?) -> Void) {
        self.displays = displays
        self.kind = kind
        self.onClick = onClick
    }

    func show(_ next: [UInt64: BarAnchor], remaining: Int) {
        guard next != anchors || panels.isEmpty else { return }
        hide()
        anchors = next
        let top = displays.screens[0].bounds.height
        for screen in displays.screens {
            let existing = next[screen.panel.number]
            let slots = (1...20).filter { displays.screens[displays.destination($0) - 1] == screen }
            let area = existing?.bounds ?? Rect(screen.work.x + 8, screen.work.y + 5, slots.count * 28, 34)
            let rail = CGRect(x: area.x, y: top - area.bottom, width: area.width, height: area.height)
            add(rail, rail: true, slots: kind == .proof ? [] : slots, remaining: remaining)
            let button = CGRect(x: screen.work.x + (screen.work.width - 376) / 2,
                                y: top - screen.work.bottom + 14, width: 376, height: 38)
            add(button, rail: false, slots: [], remaining: remaining)
        }
    }

    private func add(_ rect: CGRect, rail: Bool, slots: [Int], remaining: Int) {
        let view = TrialView(rect.size, rail: rail, slots: slots, click: onClick)
        view.update(presentation, remaining: remaining)
        views.append(view)
        panels.append(TrialPanel(frame: rect, content: view, rail: rail))
    }

    func update(_ state: RailState?, remaining: Int) {
        self.state = state
        let next = presentation
        for view in views { view.update(next, remaining: remaining) }
    }

    func hide() {
        for panel in panels { panel.ignoresMouseEvents = true; panel.orderOut(nil); panel.close() }
        panels.removeAll()
        views.removeAll()
    }
}
