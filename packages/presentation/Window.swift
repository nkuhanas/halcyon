// The AppKit loop is entered only by explicit --window. Input belongs to this
// view. No global registration, event monitor or synthetic OS event.
import AppKit
import QuartzCore
import HalcyonAppearance
import DesktopProfile

@MainActor
private final class PreviewView: NSView {
    let preview: Preview
    let timing = FrameTiming()
    private var link: ObservationLink?
    private let rails = [RailView(frame: .zero), RailView(frame: .zero)]
    private var pointerArea: NSTrackingArea?
    private var playback: Timer?
    private var clear: Timer?
    private var expiry: Timer?
    private var scrollY: CGFloat = 0

    init(frame: NSRect, feed: OpenFeed?) {
        preview = Preview(supportsShadow: feed != nil)
        super.init(frame: frame)
        if let feed {
            link = ObservationLink(view: preview, open: feed) { [weak self] inventoryChanged in
                guard let self else { return }
                // A clock tick or a sample-only refresh must not repaint the
                // entire window. Each attached rail checks its own content.
                self.synchronizeRails()
                self.scheduleExpiry()
                if inventoryChanged || self.preview.panel != nil { self.needsDisplay = true }
            }
        }
        preview.usesRailSubviews = true
        for rail in rails {
            rail.isHidden = true
            addSubview(rail)
        }
    }

    func applyTheme(_ theme: DesktopTheme) {
        guard preview.palette?.theme != theme else { return }
        preview.palette = PreviewPalette(theme)
        for child in rails { child.palette = preview.palette }
        needsDisplay = true
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func makeBackingLayer() -> CALayer {
        let surface = WorkbenchLayer()
        surface.timing = timing
        return surface
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, preview.visible else { return }
        let start = FrameTiming.now
        preview.draw(context, size: bounds.size) { self.needsToDraw($0) }
        timing.drew(start: start, end: FrameTiming.now)
    }

    override func layout() {
        super.layout()
        synchronizeRails()
    }

    private func synchronizeRails() {
        // With a modal scrim, composite the underlying rails into the same
        // CGContext as the other dimmed content and hide the foreground views.
        let visible = preview.visible && preview.panel == nil
        let values = visible ? preview.rails(in: bounds.size) : []
        for (i, child) in rails.enumerated() {
            guard values.indices.contains(i) else {
                child.configure(nil, focused: nil, keyboard: false)
                continue
            }
            let value = values[i]
            let focus = preview.keyboard ?? preview.pointer.flatMap { point in
                value.controls.first { $0.frame.contains(point) }
            }
            let frame = focus.flatMap { value.frame.contains($0.frame) ? $0.frame : nil }
            child.configure(value, focused: frame, keyboard: preview.keyboard != nil)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerArea { removeTrackingArea(pointerArea) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited,
                                  .mouseMoved, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        pointerArea = area
    }

    func stop() {
        link?.stop()
        playback?.invalidate()
        playback = nil
        clear?.invalidate()
        clear = nil
        expiry?.invalidate()
        expiry = nil
    }

    func updateVisibility() {
        let visible = window.map { $0.occlusionState.contains(.visible) && !$0.isMiniaturized } ?? false
        if !visible { stop() }
        if visible != preview.visible {
            preview.setVisibility(visible)
            timing.visibility(visible)
            if visible { needsDisplay = true }
        }
        synchronizeRails()
        guard visible else { return }
        link?.synchronize()
        scheduleExpiry()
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

    private func scheduleExpiry() {
        expiry?.invalidate()
        expiry = nil
        if let delay = link?.nextWake {
            expiry = Timer.scheduledTimer(timeInterval: max(0.002, delay), target: self, selector: #selector(expireSample),
                                          userInfo: nil, repeats: false)
        }
    }

    @objc private func expireSample() {
        expiry = nil
        let invalidated = link?.age() == true
        synchronizeRails()
        if invalidated || preview.panel != nil { needsDisplay = true }
        scheduleExpiry()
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
        synchronizeRails()
        setNeedsDisplay(CGRect(0, bounds.height - 42, bounds.width, 42))
    }

    override func mouseMoved(with event: NSEvent) { updateHover(local(event)) }
    override func mouseExited(with event: NSEvent) { updateHover(nil) }

    func resignInput() {
        preview.cancelPress()
        synchronizeRails()
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) { mouseMoved(with: event) }

    private func committed(_ event: NSEvent, _ receipt: UInt64) {
        timing.committed(timestamp: event.timestamp, received: receipt, at: FrameTiming.now)
    }

    override func mouseDown(with event: NSEvent) {
        let receipt = FrameTiming.now
        _ = link?.age()
        let damage = preview.mouseDown(local(event))
        committed(event, receipt)
        synchronizeRails()
        if let damage {
            for frame in damage { setNeedsDisplay(frame) }
        } else { needsDisplay = true }
    }

    override func mouseUp(with event: NSEvent) {
        let receipt = FrameTiming.now
        _ = link?.age()
        let damage = preview.mouseUp(local(event))
        committed(event, receipt)
        redraw(damage: damage)
    }

    override func scrollWheel(with event: NSEvent) {
        let receipt = FrameTiming.now
        guard preview.scrollable else {
            super.scrollWheel(with: event)
            return
        }
        scrollY -= event.scrollingDeltaY
        let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 28 : 1
        let rows = Int(scrollY / threshold)
        if rows != 0 {
            _ = link?.age()
            preview.scroll(rows)
            committed(event, receipt)
            scrollY -= CGFloat(rows) * threshold
            synchronizeRails()
            needsDisplay = true
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let receipt = FrameTiming.now
        if preview.shadow == nil,
            event.modifierFlags.intersection([.command, .option, .shift, .control]) == .command,
            event.charactersIgnoringModifiers?.lowercased() == "k"
        {
            if !event.isARepeat {
                preview.key(.commands)
                committed(event, receipt)
                redraw()
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let receipt = FrameTiming.now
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
        case let code where (code <= 47 || code == 50) && preview.panel == nil && preview.shadow == nil:
            // One content-free ordinal regardless of the physical key or
            // current keyboard layout. Do not extract or retain its text.
            key = .input
        default:
            guard preview.panel == .palette, let text = event.characters else {
                super.keyDown(with: event)
                return
            }
            key = !text.isEmpty && text.unicodeScalars.allSatisfy {
                !CharacterSet.controlCharacters.contains($0) && $0.value < 0xf700
            } ? .text(text) : nil
        }
        if link?.age() == true { needsDisplay = true }
        if case .input = key {
            let damage = preview.advanceInput(in: bounds.size)
            committed(event, receipt)
            redraw(damage: damage)
        } else if let key, preview.key(key) {
            committed(event, receipt)
            redraw()
        } else { super.keyDown(with: event) }
    }
}

@MainActor
package final class PreviewWindow: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow?
    private var content: PreviewView?
    private var feed: OpenFeed?
    private var closed = false
    private let themes = ThemeSelection(profile: ProfileSnapshot.installed?.profile.id,
                                        base: ProfileSnapshot.installed?.profile.theme)
    private var themeMenu: [NSMenuItem] = []

    package static func launch(feed: OpenFeed? = nil) {
        let app = NSApplication.shared
        let controller = PreviewWindow()
        controller.feed = feed
        app.delegate = controller
        app.setActivationPolicy(.regular)
        withExtendedLifetime(controller) { app.run() }
    }

    package func applicationDidFinishLaunching(_ notification: Notification) {
        let appMenu = NSMenu()
        let app = NSMenuItem()
        appMenu.addItem(app)
        let items = NSMenu()
        items.addItem(withTitle: "Print Timing Summary", action: #selector(summary), keyEquivalent: "").target = self
        items.addItem(.separator())
        items.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        items.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        items.addItem(withTitle: "Quit Halcyon Preview", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        app.submenu = items

        // Only the real app menu changes a personal preference. A simulated
        // action or an agent grant cannot reach the suite's appearance.
        let root = NSMenuItem(title: "Theme", action: nil, keyEquivalent: "")
        appMenu.addItem(root)
        let menu = NSMenu(title: "Theme")
        for option in DesktopTheme.allCases {
            let item = menu.addItem(withTitle: option.name, action: #selector(chooseTheme(_:)), keyEquivalent: "")
            item.representedObject = option.rawValue
            item.target = self
            themeMenu.append(item)
        }
        root.submenu = menu
        NSApp.mainMenu = appMenu

        let view = PreviewView(frame: NSRect(x: 0, y: 0, width: 1224, height: 724), feed: feed)
        view.wantsLayer = true
        view.layerContentsRedrawPolicy = .duringViewResize
        view.layer?.drawsAsynchronously = false
        let host = NSWindow(contentRect: view.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                            backing: .buffered, defer: false)
        host.title = feed == nil ? "Halcyon — Offline Desktop" : "Halcyon — Desktop Preview"
        host.appearance = NSAppearance(named: .darkAqua)
        host.contentMinSize = Preview.minimum
        host.isReleasedWhenClosed = false
        host.contentView = view
        host.delegate = self
        host.center()
        content = view
        window = host
        themes.observe { [weak self] choice in self?.displayTheme(choice) }
        displayTheme(themes.current)
        host.makeKeyAndOrderFront(nil)
        host.makeFirstResponder(view)
        view.updateVisibility()
    }

    private func displayTheme(_ choice: DesktopTheme) {
        content?.applyTheme(choice)
        for item in themeMenu {
            item.state = (item.representedObject as? String) == choice.rawValue ? .on : .off
        }
    }

    @objc private func chooseTheme(_ item: NSMenuItem) {
        guard !closed, themeMenu.contains(where: { $0 === item }),
              let id = item.representedObject as? String, let next = DesktopTheme(rawValue: id) else { return }
        if !themes.choose(next) { NSSound.beep() }
    }

    @objc private func summary() {
        if let content { print(content.timing.summary) }
    }

    private func shutdown() {
        guard !closed else { return }
        closed = true
        themes.stop()
        content?.stop()
        content?.preview.setVisibility(false)
        summary()
    }

    package func windowDidResize(_ notification: Notification) {
        content?.timing.resized()
        content?.preview.invalidateInput()
        content?.needsLayout = true
        content?.needsDisplay = true
    }

    package func windowDidChangeOcclusionState(_ notification: Notification) { content?.updateVisibility() }
    package func windowDidMiniaturize(_ notification: Notification) { content?.updateVisibility() }
    package func windowDidDeminiaturize(_ notification: Notification) {
        themes.refresh()
        content?.updateVisibility()
    }
    package func windowDidBecomeKey(_ notification: Notification) { themes.refresh() }
    package func windowDidResignKey(_ notification: Notification) { content?.resignInput() }
    package func windowWillClose(_ notification: Notification) { shutdown() }
    package func applicationWillTerminate(_ notification: Notification) { shutdown() }
    package func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
