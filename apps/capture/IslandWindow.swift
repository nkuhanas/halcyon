import AppKit
import HalcyonUI
import CaptureMedia
import CaptureUI
import HalcyonAppearance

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
        view.disarm()
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        view.saved = nil
    }
}
