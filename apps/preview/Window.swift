// The only entry to AppKit is the explicit --window mode. The event methods
// below are local to this view. No hooks, event taps or global registrations.
import AppKit
import QuartzCore

@MainActor
private final class PreviewView: NSView {
    let preview = Preview()
    private var pointerArea: NSTrackingArea?
    private var playback: Timer?
    private var clear: Timer?
    private var scrollY: CGFloat = 0

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        preview.draw(context, size: bounds.size) { self.needsToDraw($0) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerArea { removeTrackingArea(pointerArea) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited,
                                  .mouseMoved, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        pointerArea = area
    }

    func stopTimers() {
        playback?.invalidate()
        playback = nil
        clear?.invalidate()
        clear = nil
    }

    func updateVisibility() {
        let visible = window.map { $0.occlusionState.contains(.visible) && !$0.isMiniaturized } ?? false
        if visible != preview.visible {
            preview.setVisibility(visible)
            if visible { needsDisplay = true }
        }
        guard visible else {
            stopTimers()
            return
        }
        if !preview.needsClock {
            playback?.invalidate()
            playback = nil
        } else if playback == nil {
            // One logical clock for the whole scenario. Never run a clock per widget.
            let timer = Timer.scheduledTimer(timeInterval: 0.1, target: self, selector: #selector(step),
                                             userInfo: nil, repeats: true)
            timer.tolerance = 0.01
            playback = timer
        }
    }

    @objc private func step() {
        let previous = preview.hud
        let damage = preview.advancePlayback(in: bounds.size)
        redraw(resetHUD: previous != preview.hud, damage: damage)
    }

    @objc private func expireHUD() {
        clear = nil
        preview.clearHUD()
        needsDisplay = true
    }

    private func redraw(resetHUD: Bool = true, damage: [CGRect]? = nil) {
        if resetHUD {
            clear?.invalidate()
            clear = nil
            if preview.hud != nil {
                clear = Timer.scheduledTimer(timeInterval: 2.5, target: self, selector: #selector(expireHUD),
                                             userInfo: nil, repeats: false)
            }
        }
        updateVisibility()
        if let damage {
            for rect in damage { setNeedsDisplay(rect) }
        } else { needsDisplay = true }
    }

    private func local(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    private func updateHover(_ point: CGPoint?) {
        let old = preview.pointer.flatMap(preview.find)
        let focused = preview.keyboard
        guard preview.hover(point) else { return }
        for item in [old, focused, point.flatMap(preview.find)].compactMap({ $0 }) {
            setNeedsDisplay(item.frame)
        }
        setNeedsDisplay(CGRect(0, bounds.height - 42, bounds.width, 42))
    }

    override func mouseMoved(with event: NSEvent) { updateHover(local(event)) }
    override func mouseExited(with event: NSEvent) { updateHover(nil) }

    override func mouseDown(with event: NSEvent) {
        preview.mouseDown(local(event))
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) { mouseMoved(with: event) }

    override func mouseUp(with event: NSEvent) {
        preview.mouseUp(local(event))
        redraw()
    }

    override func scrollWheel(with event: NSEvent) {
        guard preview.panel == .palette || preview.panel == .history else {
            super.scrollWheel(with: event)
            return
        }
        scrollY -= event.scrollingDeltaY
        let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 28 : 1
        let rows = Int(scrollY / threshold)
        if rows != 0 {
            preview.scroll(rows)
            scrollY -= CGFloat(rows) * threshold
            needsDisplay = true
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .option, .shift, .control]) == .command,
            event.charactersIgnoringModifiers?.lowercased() == "k"
        {
            if !event.isARepeat { preview.key(.commands); redraw() }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let key: Preview.Key?
        if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 53: key = .escape
        case 48: key = event.modifierFlags.contains(.shift) ? .previous : .tab
        case 36, 76: key = event.isARepeat ? nil : .enter
        case 126: key = .up
        case 125: key = .down
        case 51: key = .backspace
        case 124: key = .step
        case 49 where preview.panel != .palette: key = event.isARepeat ? nil : .play
        default:
            guard preview.panel == .palette, let text = event.characters else {
                super.keyDown(with: event)
                return
            }
            key = !text.isEmpty && text.unicodeScalars.allSatisfy {
                !CharacterSet.controlCharacters.contains($0) && $0.value < 0xf700
            } ? .text(text) : nil
        }
        if let key, preview.key(key) { redraw() } else { super.keyDown(with: event) }
    }
}

@MainActor
final class PreviewWindow: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow?
    private var content: PreviewView?

    static func launch() {
        let app = NSApplication.shared
        let controller = PreviewWindow()
        app.delegate = controller
        app.setActivationPolicy(.regular)
        withExtendedLifetime(controller) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let appMenu = NSMenu()
        let app = NSMenuItem()
        appMenu.addItem(app)
        let items = NSMenu()
        items.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        items.addItem(withTitle: "Quit Halcyon Preview", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        app.submenu = items
        NSApp.mainMenu = appMenu

        let view = PreviewView(frame: NSRect(x: 0, y: 0, width: 1224, height: 724))
        view.wantsLayer = true
        view.layerContentsRedrawPolicy = .duringViewResize
        view.layer?.drawsAsynchronously = false
        let host = NSWindow(contentRect: view.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                            backing: .buffered, defer: false)
        host.title = "Halcyon — Offline Desktop"
        host.appearance = NSAppearance(named: .darkAqua)
        host.contentMinSize = Preview.minimum
        host.isReleasedWhenClosed = false
        host.contentView = view
        host.delegate = self
        host.center()
        content = view
        window = host
        host.makeKeyAndOrderFront(nil)
        host.makeFirstResponder(view)
        NSApp.activate()
        view.updateVisibility()
    }

    func windowDidResize(_ notification: Notification) {
        content?.preview.invalidateInput()
        content?.needsDisplay = true
    }

    func windowDidChangeOcclusionState(_ notification: Notification) { content?.updateVisibility() }
    func windowDidMiniaturize(_ notification: Notification) { content?.updateVisibility() }
    func windowDidDeminiaturize(_ notification: Notification) { content?.updateVisibility() }
    func windowDidResignKey(_ notification: Notification) {
        content?.preview.cancelPress()
        content?.needsDisplay = true
    }
    func windowWillClose(_ notification: Notification) { content?.stopTimers() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
