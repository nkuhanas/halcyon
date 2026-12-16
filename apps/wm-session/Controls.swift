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

    init(frame: CGRect, content: NSView) {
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
        hasShadow = true
        backgroundColor = .clear
        animationBehavior = .none
        contentView = content
        setFrame(frame, display: false)
        orderFrontRegardless()
    }
}

@MainActor private final class TrialView: NSView {
    private let colors = DesktopTheme.selected.colors
    private let click: () -> Void
    private var state: RailState?
    private var remaining = 0
    private var pressed = false

    init(_ size: CGSize, click: @escaping () -> Void) {
        self.click = click
        super.init(frame: CGRect(origin: .zero, size: size))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        toolTip = "End this trial and give control back to AeroSpace"
    }
    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func update(_ next: RailState?, remaining: Int) {
        guard next != state || remaining != self.remaining else { return }
        state = next
        self.remaining = remaining
        needsDisplay = true
        setAccessibilityLabel("Restore AeroSpace · \(remaining) seconds left")
    }

    override func mouseDown(with event: NSEvent) {
        pressed = true
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        defer { pressed = false; needsDisplay = true }
        if pressed && bounds.contains(convert(event.locationInWindow, from: nil)) { click() }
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
        pill(bounds, colors.base, radius: 12)
        let button = CGRect(x: bounds.width - 146, y: 5, width: 141, height: bounds.height - 10)
        pill(button, pressed ? colors.green : colors.blue)
        text("Restore AeroSpace", button, colors.crust)
        let left = CGRect(x: 4, y: 0, width: button.minX - 8, height: bounds.height)
        text("\(state?.status ?? "Halcyon")  ·  \(remaining)s", left, colors.text)
    }
}

@MainActor final class Controls {
    private var panels: [TrialPanel] = []
    private var views: [TrialView] = []
    private let displays: DisplayCut
    private let onClick: () -> Void
    private(set) var state: RailState?
    var stream = false
    private var presentation: RailState? {
        var next = state
        if stream { next?.status = "Moonlight" }
        return next
    }

    init(_ displays: DisplayCut, onClick: @escaping () -> Void) {
        self.displays = displays
        self.onClick = onClick
    }

    // Timed trials own a restore button only. Workspace numbers always live
    // in the real 34-point rail, regardless of either provider's freshness.
    func show(remaining: Int) {
        guard panels.isEmpty else { return }
        let top = displays.screens[0].bounds.height
        for screen in displays.screens {
            let button = CGRect(x: screen.work.x + (screen.work.width - 376) / 2,
                                y: top - screen.work.bottom + 14, width: 376, height: 38)
            let view = TrialView(button.size, click: onClick)
            view.update(presentation, remaining: remaining)
            views.append(view)
            panels.append(TrialPanel(frame: button, content: view))
        }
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
