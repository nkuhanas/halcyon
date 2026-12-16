import AppKit
import HalcyonUI
import CaptureMedia
import CaptureUI
import HalcyonAppearance

/// A real AppKit button provides standard release tracking and accessibility.
/// The parent paints the entire card from the same geometry as the tests.
private final class HitButton: NSButton {
    var operation: CardAction?
    override func draw(_ dirtyRect: NSRect) {}
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseEntered(with event: NSEvent) { (superview as? IslandView)?.hover = operation }
    override func mouseExited(with event: NSEvent) { (superview as? IslandView)?.hover = nil }
}

private final class IslandView: NSView, NSDraggingSource {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    var hover: CardAction? { didSet { needsDisplay = true } }
    var action: ((CardAction) -> Void)?
    var dragging = false
    var card = Card.launch
    var theme = DesktopTheme.standard
    var saved: SavedCapture?
    var attached = false
    private var controls = [HitButton]()

    func configure(_ next: Card) {
        card = next
        let items = next.buttons
        if controls.map(\.operation) != items.map(\.action) {
            for button in controls { button.removeFromSuperview() }
            hover = nil
            controls = items.map { item in
                let button = HitButton(frame: item.rect)
                button.title = ""
                button.isBordered = false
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
        needsDisplay = true
    }

    @objc private func invoke(_ sender: HitButton) {
        guard let command = sender.operation, controls.contains(sender) else { return }
        action?(command)
    }

    override func cancelOperation(_ sender: Any?) { action?(.close) }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { action?(.close) } else { super.keyDown(with: event) }
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill(using: .copy)
        card.draw(theme: theme, attached: attached, hover: hover)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let saved, let rect = card.dragTarget,
              rect.contains(convert(event.locationInWindow, from: nil)) else { return }
        let item = NSDraggingItem(pasteboardWriter: saved.file as NSURL)
        let preview = saved.thumbnail.map { NSImage(cgImage: $0, size: .zero) } ??
                      NSWorkspace.shared.icon(forFile: saved.file.path)
        item.setDraggingFrame(rect, contents: preview)
        dragging = true
        beginDraggingSession(with: [item], event: event, source: self)
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dragging = false
    }
}

@MainActor
final class IslandWindow {
    private let view = IslandView(frame: .zero)
    private var panel: SurfacePanel?
    private var keyboard = false
    private var anchor: IslandAnchor?
    var action: ((CardAction) -> Void)? { didSet { view.action = action } }
    var card: Card { view.card }
    var held: Bool {
        view.dragging || panel?.frame.contains(NSEvent.mouseLocation) == true
    }

    init(theme: DesktopTheme) { view.theme = theme }

    func repaint(_ theme: DesktopTheme) {
        view.theme = theme
        view.needsDisplay = true
    }

    func present(_ card: Card, screen: Surface? = nil, saved: SavedCapture? = nil) {
        let wantsKeyboard: Bool
        switch card {
        case .launch, .permission: wantsKeyboard = true
        default: wantsKeyboard = false
        }
        if panel == nil || wantsKeyboard != keyboard {
            hide()
            keyboard = wantsKeyboard
            panel = SurfacePanel(view, role: keyboard ? .prompt : .transient)
            panel?.hasShadow = true
        }
        guard let panel else { return }
        if let screen {
            anchor = NSScreen.screens.first(where: { $0.captureSurface == screen })?.anchor
        }
        if anchor == nil {
            let screens = NSScreen.screens
            let active = screens.first { $0.frame.contains(NSEvent.mouseLocation) }
            anchor = (active ?? screens.first)?.anchor
        }
        guard let anchor else { return }
        let frame = anchor.place(card.size)
        view.attached = anchor.attached
        view.saved = saved
        if frame != panel.frame { panel.setFrame(frame, display: false) }
        view.configure(card)
        if !panel.isVisible {
            panel.orderFrontRegardless()
            if keyboard {
                panel.makeKeyAndOrderFront(nil)
                panel.makeFirstResponder(view)
            }
        }
    }

    func resetAnchor() { anchor = nil }
    func hide() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        view.saved = nil
    }
}
