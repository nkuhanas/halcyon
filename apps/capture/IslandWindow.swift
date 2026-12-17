import AppKit
import HalcyonUI
import CaptureMedia
import CaptureUI
import HalcyonAppearance

@MainActor
final class IslandWindow: NSObject, NSDraggingSource {
    private let view = IslandView(frame: .zero)
    private var panel: SurfacePanel?
    private var keyboard = false
    private var dragging = false
    private var saved: SavedCapture?
    private var anchor: IslandAnchor?
    var action: ((CardAction) -> Void)? { didSet { view.action = action } }
    var card: Card { view.card }
    var held: Bool {
        dragging || panel?.frame.contains(NSEvent.mouseLocation) == true
    }

    init(theme: DesktopTheme) {
        super.init()
        view.theme = theme
        view.dragPreview = { [weak self] event, rect in self?.beginDrag(event, from: rect) }
    }

    // Only the installed host gets a file URL. The shared view can ask
    // for a drag without interacting with the OS workspace or pasteboard.
    private func beginDrag(_ event: NSEvent, from rect: CGRect) {
        guard let saved, !dragging, panel?.isVisible == true, event.window === panel,
              card.dragTarget == rect else { return }
        let item = NSDraggingItem(pasteboardWriter: saved.file as NSURL)
        let preview = saved.thumbnail.map { NSImage(cgImage: $0, size: .zero) } ??
                      NSWorkspace.shared.icon(forFile: saved.file.path)
        item.setDraggingFrame(rect, contents: preview)
        dragging = true
        view.beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dragging = false
    }

    func repaint(_ theme: DesktopTheme) {
        view.theme = theme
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
        self.saved = saved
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
        view.disarm()
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        saved = nil
    }
}
