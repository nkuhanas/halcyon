import AppKit
import HalcyonUI
import CaptureMedia
import HalcyonAppearance

/// A real AppKit button provides standard release tracking and accessibility.
/// The parent paints the entire card from the same geometry as the tests.
private final class HitButton: NSButton {
    var operation: CardAction?
    override func draw(_ dirtyRect: NSRect) {}
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseEntered(with event: NSEvent) { (superview as? IslandView)?.hover = operation }
    override func mouseExited(with event: NSEvent) {
        if let host = superview as? IslandView, host.hover == operation { host.hover = nil }
    }
    override func mouseDown(with event: NSEvent) {
        guard let host = superview as? IslandView else { return }
        host.pressed = operation
        defer { host.pressed = nil }
        super.mouseDown(with: event)
    }
}

/// No acquisition authority. The host supplies actions and can disarm a
/// presented generation while AppKit is tracking a button release.
package final class IslandView: NSView, NSDraggingSource {
    override package var isFlipped: Bool { true }
    override package var acceptsFirstResponder: Bool { true }
    override package func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    package var hover: CardAction? {
        didSet {
            guard hover != oldValue else { return }
            if case .start(let kind) = hover, case .launch = card {
                rail.select(kind)
                point(animated: true)
            }
            needsDisplay = true
        }
    }
    fileprivate var pressed: CardAction? { didSet { needsDisplay = true } }
    package var action: ((CardAction) -> Void)?
    package private(set) var dragging = false
    package private(set) var card = Card.launch
    package private(set) var rail = ModeRail()
    package var theme = DesktopTheme.standard {
        didSet {
            point(animated: false)
            needsDisplay = true
        }
    }
    package var saved: SavedCapture?
    package var attached = false
    private var controls = [HitButton]()
    private lazy var marker = SelectorView(theme: theme, direction: .up, size: rail.marker.width)

    package func disarm() {
        for button in controls {
            button.target = nil
            button.action = nil
            button.removeFromSuperview()
        }
        controls.removeAll(keepingCapacity: true)
        marker.removeFromSuperview()
        pressed = nil
        hover = nil
    }

    package func configure(_ next: Card) {
        let sameTimer: Bool
        if case .recording(let oldKind, _, _, let oldExpanded) = card,
           case .recording(let newKind, _, _, let newExpanded) = next {
            sameTimer = oldKind == newKind && oldExpanded == newExpanded
        } else { sameTimer = false }
        if !sameTimer { disarm() }
        card = next
        let items = next.buttons
        if controls.isEmpty {
            controls = items.map { item in
                let button = HitButton(frame: item.rect)
                button.title = ""
                button.isBordered = false
                button.refusesFirstResponder = true
                button.setButtonType(.momentaryPushIn)
                button.action = #selector(invoke(_:))
                button.operation = item.action
                button.target = self
                button.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                                      owner: button, userInfo: nil))
                addSubview(button)
                return button
            }
        }
        for (control, item) in zip(controls, items) {
            control.frame = item.rect
            control.setAccessibilityLabel(item.accessibility)
        }
        if case .launch = card {
            rail = ModeRail()
            point(animated: false)
            addSubview(marker)
            setAccessibilityLabel("Capture. Use left and right arrows to choose a mode. Return to start. Escape to close.")
        } else {
            setAccessibilityLabel(nil)
        }
        needsDisplay = true
    }

    private func point(animated: Bool) {
        guard case .launch = card else { return }
        let frame = rail.marker
        marker.point(at: CGPoint(x: frame.midX, y: frame.midY), theme: theme, animated: animated)
        for button in controls {
            if case .start(let mode) = button.operation {
                button.setAccessibilityValue(mode == rail.current ? "Selected" : "")
            }
        }
    }

    @objc private func invoke(_ sender: HitButton) {
        guard let command = sender.operation, controls.contains(sender) else { return }
        action?(command)
    }

    override package func cancelOperation(_ sender: Any?) { action?(.close) }
    override package func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if event.keyCode == 53 { action?(.close); return }
        guard modifiers.isEmpty && navigate(keyCode: event.keyCode, repeated: event.isARepeat)
        else { super.keyDown(with: event); return }
    }

    @discardableResult
    package func navigate(keyCode: UInt16, repeated: Bool = false) -> Bool {
        guard case .launch = card, marker.superview === self, pressed == nil else { return false }
        switch keyCode {
        case 123, 124:
            hover = nil
            rail.step(right: keyCode == 124)
            point(animated: true)
            needsDisplay = true
        case 36, 76:
            guard !repeated else { return true }
            action?(.start(rail.current))
        default: return false
        }
        return true
    }
    override package func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill(using: .copy)
        card.draw(theme: theme, attached: attached, hover: hover, pressed: pressed, rail: rail, inlineMarker: false)
    }

    override package func mouseDragged(with event: NSEvent) {
        guard let saved, let rect = card.dragTarget,
              rect.contains(convert(event.locationInWindow, from: nil)) else { return }
        let item = NSDraggingItem(pasteboardWriter: saved.file as NSURL)
        let preview = saved.thumbnail.map { NSImage(cgImage: $0, size: .zero) } ??
                      NSWorkspace.shared.icon(forFile: saved.file.path)
        item.setDraggingFrame(rect, contents: preview)
        dragging = true
        beginDraggingSession(with: [item], event: event, source: self)
    }
    package func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }
    package func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dragging = false
    }
}
