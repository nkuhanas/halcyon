import AppKit
import HalcyonUI
import CaptureMedia
import CaptureUI
import HalcyonAppearance

@MainActor
final class Picker {
    let cut: DesktopCut
    let kind: CaptureKind
    var theme: DesktopTheme { didSet { refresh() } }
    private var panels = [SurfacePanel]()
    private var views = [RegionView]()
    private var done: ((RequestedArea?) -> Void)?
    private(set) var target: WindowPick?
    private(set) var picking = false
    private var pointing: UInt32?
    private var hitTest: Task<Void, Never>?
    private var latestPoint: CGPoint?

    init(cut: DesktopCut, kind: CaptureKind, theme: DesktopTheme) {
        self.cut = cut
        self.kind = kind
        self.theme = theme
    }

    func show(_ submit: @escaping (RequestedArea?) -> Void) {
        done = submit
        pointing = try? Surface.under(NSEvent.mouseLocation, in: cut.screens).id
        for screen in cut.screens {
            let view = RegionView(screen, self)
            views.append(view)
            let panel = SurfacePanel(view, role: .selection)
            panel.hasShadow = false
            panel.setFrame(screen.frame, display: false)
            panel.orderFrontRegardless()
            panels.append(panel)
        }
        let key = views.first(where: { $0.selection.screen.id == pointing }) ?? views.first
        key?.window?.makeKeyAndOrderFront(nil)
        key?.window?.makeFirstResponder(key)
    }

    func finish(_ result: RequestedArea? = nil) {
        cancelHitTest()
        let action = done
        done = nil
        for panel in panels { panel.orderOut(nil) }
        panels.removeAll()
        views.removeAll()
        action?(result)
    }

    func refresh() {
        for view in views { view.needsDisplay = true }
    }

    private func cancelHitTest() {
        hitTest?.cancel()
        hitTest = nil
        latestPoint = nil
    }

    func follow(_ screen: Surface, _ point: CGPoint, immediate: Bool = true) {
        if screen.id != pointing { pointing = screen.id; refresh() }
        guard picking else { return }
        let origin = cut.bounds(screen).origin
        let input = CGPoint(x: origin.x + point.x, y: origin.y + point.y)
        if immediate {
            cancelHitTest()
            highlight(input)
            return
        }
        // WindowServer enumeration is only needed in explicit window mode.
        // Sample the latest hover once per interval even on a high-rate mouse.
        latestPoint = input
        guard hitTest == nil else { return }
        hitTest = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(32)) } catch { return }
            guard let self, let point = self.latestPoint else { return }
            self.hitTest = nil
            self.highlight(point)
        }
    }

    private func highlight(_ point: CGPoint) {
        let next = WindowPick.at(point)
        let changed = next?.id != target?.id || next?.frame != target?.frame
        target = next
        if changed { refresh() }
    }

    func toggleWindow() {
        guard kind == .still else { return }
        cancelHitTest()
        picking.toggle()
        for view in views { view.window?.invalidateCursorRects(for: view) }
        target = nil
        let p = NSEvent.mouseLocation
        reset(except: nil)
        if let screen = try? Surface.under(p, in: cut.screens) {
            follow(screen, CGPoint(x: p.x - screen.frame.minX, y: screen.frame.maxY - p.y))
        }
        refresh()
    }

    func reset(except active: RegionView?) {
        for view in views where view !== active {
            view.selection = Selection(kind, screen: view.selection.screen)
            view.needsDisplay = true
        }
    }

    func instructions(_ screen: Surface) -> Bool { pointing == screen.id }

    func key(_ event: NSEvent) {
        if event.keyCode == 53 { finish(); return }
        if event.keyCode == 49, !event.isARepeat { toggleWindow(); return }
        guard let view = views.first(where: { $0.selection.ready }) else { return }
        let delta: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 36, 76: view.confirm()
        case 123: view.selection.nudge(x: -delta, y: 0)
        case 124: view.selection.nudge(x: delta, y: 0)
        case 125: view.selection.nudge(x: 0, y: delta)
        case 126: view.selection.nudge(x: 0, y: -delta)
        default: return
        }
        view.needsDisplay = true
    }
}

final class RegionView: NSView {
    private weak var picker: Picker?
    var selection: Selection
    private var hovered: Selection.Tap?
    private var pressed: Selection.Tap?
    private var picked: WindowPick?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(_ screen: Surface, _ picker: Picker) {
        self.picker = picker
        self.selection = Selection(picker.kind, screen: screen)
        super.init(frame: screen.bounds)
        setAccessibilityLabel("Select a capture area. Escape cancels.")
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseMoved, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func keyDown(with event: NSEvent) { picker?.key(event) }
    override func cancelOperation(_ sender: Any?) { picker?.finish() }
    override func rightMouseDown(with event: NSEvent) { picker?.finish() }

    override func draw(_ dirtyRect: NSRect) {
        guard let picker else { return }
        NSColor.clear.setFill()
        dirtyRect.fill(using: .copy)
        let screen = selection.screen
        let origin = picker.cut.bounds(screen).origin
        let target = picker.target?.frame.offsetBy(dx: -origin.x, dy: -origin.y).intersection(bounds)
        selection.draw(theme: picker.theme, window: target?.isEmpty == false ? target : nil,
                       picking: picker.picking, instructions: picker.instructions(screen),
                       hover: hovered, pressed: pressed)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: picker?.picking == true ? .pointingHand : .crosshair)
        for (_, rect) in selection.buttons { addCursorRect(rect, cursor: .pointingHand) }
    }
    private func local(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    override func mouseMoved(with event: NSEvent) {
        let point = local(event)
        let target = selection.hit(point)
        if hovered != target { hovered = target; needsDisplay = true }
        picker?.follow(selection.screen, point, immediate: false)
    }

    override func mouseDown(with event: NSEvent) {
        guard let picker else { return }
        window?.makeFirstResponder(self)
        let point = local(event)
        let highlighted = picker.target
        picker.follow(selection.screen, point)
        if picker.picking {
            picked = nil
            if let shown = highlighted, let current = picker.target, shown.matches(current) {
                picked = current
            }
            return
        }
        pressed = selection.hit(point)
        guard pressed == nil else { needsDisplay = true; return }
        picker.reset(except: self)
        selection.begin(point)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        if pressed == nil, picker?.picking == false { selection.move(local(event)); needsDisplay = true }
    }

    override func mouseUp(with event: NSEvent) {
        guard let picker else { return }
        let point = local(event)
        defer {
            pressed = nil
            picked = nil
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
        if picker.picking {
            picker.follow(selection.screen, point)
            guard let picked, picked.current, let current = picker.target,
                  picked.matches(current) else { return }
            guard let plan = try? selection.screen.plan(.full, selection.screen.bounds) else { return }
            picker.finish(RequestedArea(screen: selection.screen, plan: plan, window: picked, audio: false))
        } else if let pressed {
            guard pressed == selection.hit(point) else { return }
            switch pressed {
            case .record: confirm()
            case .audio: selection.toggleAudio()
            case .cancel: picker.finish()
            }
        } else if selection.end(point), !selection.kind.records {
            confirm()
        }
    }

    func confirm() {
        guard let rect = selection.rect, let plan = try? selection.screen.plan(selection.kind, rect)
        else { return }
        picker?.finish(RequestedArea(screen: selection.screen, plan: plan, window: nil, audio: selection.audio))
    }
}
