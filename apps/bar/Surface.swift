import AppKit
import NativeBar

// A local panel never becomes an application window or owns desktop focus.
// AppKit normally clamps a window below the menu strip, which is precisely
// where this 34-point surface needs to be placed.
@MainActor
final class RailPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    init(frame: CGRect, detail: Bool = false) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        level = detail ? NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1) : .floating
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        isRestorable = false
        isExcludedFromWindowsMenu = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = detail
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = true
        setFrame(frame, display: false)
    }
}

enum GestureKind { case primary, secondary, wheel(Int) }

@MainActor
final class RailView: NSView, NSViewToolTipOwner {
    private let painter: Painter
    private let backing: Backing
    private(set) var scene: Layout?
    private var epoch: UInt64 = 0
    private var active: (gesture: Gesture, key: Key, right: Bool)?
    private var elements: [Key: NSAccessibilityElement] = [:]
    private var hovered: Key?
    private var tracking: NSTrackingArea?
    private var remainder: CGFloat = 0
    private(set) var draws: UInt64 = 0
    weak var controller: Panels?

    init?(display: DisplayFrame, painter: Painter) {
        guard let backing = Backing(display) else { return nil }
        self.painter = painter
        self.backing = backing
        super.init(frame: CGRect(origin: .zero, size: display.rail.size))
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Halcyon status bar")
    }

    required init?(coder: NSCoder) { nil }
    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func update(_ next: Layout, epoch: UInt64) {
        let old = scene
        if self.epoch != epoch {
            invalidate(active?.key)
            active = nil
            hovered = nil
            remainder = 0
            self.epoch = epoch
        }
        guard next != old else { return }
        if let held = active, !held.gesture.stillValid(in: next, generation: epoch) {
            // Losing the target even briefly cancels a held press.
            invalidate(held.key)
            active = nil
        }
        scene = next
        for area in next.damage(since: old) { damage(area) }
        if let hover = hovered, !next.pills.contains(where: { $0.key == hover }) { hovered = nil }
        if old?.pills.map(\.hit) != next.pills.map(\.hit) {
            removeAllToolTips()
            for item in next.pills { addToolTip(item.hit, owner: self, userData: nil) }
        }
        let changedKeys = old?.pills.map(\.key) != next.pills.map(\.key)
        if changedKeys { elements.removeAll(keepingCapacity: true) }
        for (index, pill) in next.pills.enumerated() {
            if !changedKeys && old?.pills[index] == pill { continue }
            let element: NSAccessibilityElement
            if let previous = elements[pill.key] {
                element = previous
            } else {
                element = NSAccessibilityElement()
                element.setAccessibilityRole(.staticText)
                element.setAccessibilityParent(self)
                elements[pill.key] = element
            }
            element.setAccessibilityLabel("\(pill.text) · \(pill.hint)")
            element.setAccessibilityFrameInParentSpace(pill.hit)
        }
        if changedKeys { setAccessibilityChildren(next.pills.compactMap { elements[$0.key] }) }
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
                       userData data: UnsafeMutableRawPointer?) -> String {
        scene?.hit(point)?.hint ?? ""
    }

    private func damage(_ area: CGRect) {
        backing.invalidate(area)
        needsDisplay = true
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        guard let scene, let layer, backing.needsPaint || layer.contents == nil else { return }
        let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let screen = scene.surface
        guard let frame = backing.image(scene, painter: painter, hover: hovered, pressed: active?.key),
              frame.width == Int(ceil(screen.rail.width * screen.scale)),
              frame.height == Int(ceil(screen.rail.height * screen.scale)) else {
            controller?.fail()
            return
        }
        layer.contentsScale = scene.surface.scale
        layer.contents = frame
        draws &+= 1
        controller?.drawTime.record(ns: clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited, .mouseMoved],
                                  owner: self)
        addTrackingArea(area)
        tracking = area
    }
    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
    private func invalidate(_ key: Key?) {
        if let key, let pill = scene?.pills.first(where: { $0.key == key }) { damage(pill.hit) }
    }

    private func setHover(_ key: Key?) {
        guard key != hovered else { return }
        invalidate(hovered)
        hovered = key
        remainder = 0
        invalidate(hovered)
    }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) { setHover(nil) }
    override func mouseMoved(with event: NSEvent) { setHover(scene?.hit(point(event))?.key) }

    private func press(_ event: NSEvent, right: Bool) {
        invalidate(active?.key)
        active = nil
        guard let scene, event.window === window, let key = scene.hit(point(event))?.key,
              let gesture = Gesture(in: scene, at: point(event), generation: epoch) else { return }
        active = (gesture, key, right)
        invalidate(key)
    }
    private func release(_ event: NSEvent, right: Bool) {
        guard let held = active else { return }
        active = nil
        invalidate(held.key)
        guard let scene, held.right == right, event.window === window,
              let action = held.gesture.release(in: scene, at: point(event), generation: epoch) else { return }
        controller?.dispatch(action, kind: right ? .secondary : .primary, from: self, epoch: epoch)
    }
    override func mouseDown(with event: NSEvent) { press(event, right: false) }
    override func rightMouseDown(with event: NSEvent) { press(event, right: true) }
    override func mouseUp(with event: NSEvent) { release(event, right: false) }
    override func rightMouseUp(with event: NSEvent) { release(event, right: true) }

    override func scrollWheel(with event: NSEvent) {
        guard event.window === window, event.momentumPhase.isEmpty,
              let target = scene?.hit(point(event))?.target, case .volume = target else { return }
        let delta = event.scrollingDeltaY
        guard delta.isFinite && delta != 0 else { return }
        let steps: Int
        if event.hasPreciseScrollingDeltas {
            if event.phase == .began || remainder.sign != delta.sign { remainder = 0 }
            remainder += min(48, max(-48, delta))
            steps = Int(remainder / 12)
            remainder -= CGFloat(steps * 12)
        } else { steps = delta > 0 ? 1 : -1 }
        if steps != 0 { controller?.dispatch(target, kind: .wheel(steps), from: self, epoch: epoch) }
    }
}

@MainActor
final class Surface {
    let display: DisplayFrame
    let panel: RailPanel
    let view: RailView
    init?(display: DisplayFrame, painter: Painter, owner: Panels) {
        guard let view = RailView(display: display, painter: painter) else { return nil }
        self.display = display
        panel = RailPanel(frame: display.rail)
        self.view = view
        view.controller = owner
        panel.contentView = view
    }

    func present() {
        panel.orderFrontRegardless()
        panel.displayIfNeeded()
    }

    func retire() {
        panel.ignoresMouseEvents = true
        view.controller = nil
        panel.orderOut(nil)
        panel.close()
    }

    // Read geometry for our own window number only. No pixels or third-party
    // metadata. Visibility in a different Space is not inferred from a draw.
    func confirmed(primaryTop: CGFloat) -> Bool {
        guard panel.windowNumber > 0, panel.isVisible, !panel.isKeyWindow, !panel.isMainWindow,
              panel.frame == display.rail, view.draws > 0,
              let contents = view.layer?.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID,
              let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(panel.windowNumber))
                    as? [[String: Any]], windows.count == 1, let row = windows.first,
              row[kCGWindowOwnerPID as String] as? Int32 == getpid(),
              row[kCGWindowNumber as String] as? Int == panel.windowNumber,
              row[kCGWindowIsOnscreen as String] as? Bool == true,
              let opacity = row[kCGWindowAlpha as String] as? NSNumber, opacity.doubleValue > 0,
              let bounds = row[kCGWindowBounds as String] as? [String: NSNumber],
              let x = bounds["X"]?.doubleValue, let y = bounds["Y"]?.doubleValue,
              let width = bounds["Width"]?.doubleValue, let height = bounds["Height"]?.doubleValue
        else { return false }
        let frame = display.rail
        return abs(x - frame.minX) < 1 && abs(y - (primaryTop - frame.maxY)) < 1
            && abs(width - frame.width) < 1 && abs(height - frame.height) < 1
    }
}
