import AppKit
import HalcyonUI
import CaptureMedia
import HalcyonAppearance

/// Pass through Halcyon's own chrome in both the picker and display
/// filter. Unknown small windows still block the pick instead of allowing
/// accidental selection of an unrelated window behind them.
package enum CaptureLayers {
    package static func omit(_ bundle: String?) -> Bool {
        bundle == "io.halcyon.wm" || bundle == "io.halcyon.capture"
    }
}

/// Pure front-to-back selection. Never click through an ambiguous
/// foreground work layer and accidentally select a different app.
package struct WindowPick: Equatable {
    package let id: CGWindowID
    package let pid: pid_t
    package let layer: WorkspaceLayer
    package let frame: CGRect
    package let point: CGPoint

    package static func choose(at point: CGPoint, in list: [[CFString: Any]], ignoring own: pid_t,
                               client: (pid_t, WorkspaceLayer) -> (bundle: String?, suite: Bool)) -> Self? {
        for row in list {
            guard let level = row[kCGWindowLayer] as? Int, let layer = WorkspaceLayer(rawValue: level),
                  let raw = row[kCGWindowBounds] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: raw),
                  frame.contains(point) else { continue }
            guard let pid = row[kCGWindowOwnerPID] as? pid_t else { return nil }
            if pid == own || (row[kCGWindowAlpha] as? Double) == 0 { continue }
            let app = client(pid, layer)
            if CaptureLayers.omit(app.bundle) { continue }
            guard layer == .tiled || app.suite, pid > 0,
                  let id = row[kCGWindowNumber] as? CGWindowID, id != 0,
                  let alpha = row[kCGWindowAlpha] as? Double, alpha > 0, alpha <= 1,
                  frame.width >= 16, frame.height >= 16 else { return nil }
            return Self(id: id, pid: pid, layer: layer, frame: frame, point: point)
        }
        return nil
    }

    package func matches(_ other: Self) -> Bool {
        id == other.id && pid == other.pid && layer == other.layer && frame == other.frame
    }
}

/// Input is already local to the origin display and flipped once by NSView.
package struct Selection {
    package enum Tap: Equatable { case record, cancel, audio }
    private enum Drag { case draw(CGPoint), move(CGPoint, CGRect), resize(CGPoint) }
    package let kind: CaptureKind
    package let screen: Surface
    package private(set) var rect: CGRect?
    package private(set) var audio = false
    private var drag: Drag?

    package init(_ kind: CaptureKind, screen: Surface) {
        self.kind = kind
        self.screen = screen
    }

    package var ready: Bool { drag == nil && rect != nil && kind.records }
    package var buttons: [(Tap, CGRect)] {
        guard let rect, ready else { return [] }
        let audio = kind == .video
        let width: CGFloat = audio ? 348 : 220
        let x = max(8, min(screen.bounds.width - width - 8, rect.midX - width / 2))
        let y = rect.maxY + 55 < screen.bounds.height ? rect.maxY + 10 : max(45, rect.minY - 51)
        var items: [(Tap, CGRect)] = []
        if audio { items.append((.audio, CGRect(x: x + 5, y: y + 5, width: 120, height: 30))) }
        items.append((.record, CGRect(x: x + width - 215, y: y + 5, width: 130, height: 30)))
        items.append((.cancel, CGRect(x: x + width - 79, y: y + 5, width: 74, height: 30)))
        return items
    }

    package func hit(_ point: CGPoint) -> Tap? {
        buttons.first(where: { $0.1.contains(point) })?.0
    }

    package mutating func toggleAudio() {
        if kind == .video && ready { audio.toggle() }
    }

    package mutating func begin(_ point: CGPoint) {
        if let rect, ready {
            for x in [rect.minX, rect.maxX] {
                for y in [rect.minY, rect.maxY] where abs(x - point.x) <= 9 && abs(y - point.y) <= 9 {
                    drag = .resize(CGPoint(x: rect.minX + rect.maxX - x, y: rect.minY + rect.maxY - y))
                    return
                }
            }
            if rect.contains(point) {
                drag = .move(point, rect)
                return
            }
        }
        drag = .draw(point)
        rect = nil
    }

    private func translate(_ original: CGRect, _ dx: CGFloat, _ dy: CGFloat) -> CGRect {
        let x = min(screen.bounds.width - original.width, max(0, (original.minX + dx).rounded()))
        let y = min(screen.bounds.height - original.height, max(0, (original.minY + dy).rounded()))
        return CGRect(origin: CGPoint(x: x, y: y), size: original.size)
    }

    package mutating func nudge(x: CGFloat, y: CGFloat) {
        if let original = rect, ready { rect = translate(original, x, y) }
    }

    package mutating func move(_ point: CGPoint) {
        switch drag {
        case .draw(let a), .resize(let a): rect = screen.area(from: a, to: point)
        case .move(let a, let original): rect = translate(original, point.x - a.x, point.y - a.y)
        case nil: break
        }
    }

    @discardableResult
    package mutating func end(_ point: CGPoint) -> Bool {
        guard drag != nil else { return false }
        move(point)
        drag = nil
        guard let rect, (try? screen.plan(kind, rect)) != nil else {
            self.rect = nil
            return false
        }
        return true
    }

    package var badge: CGRect? {
        guard let rect, !rect.isEmpty else { return nil }
        let area = screen.bounds
        let x = min(area.width - 130, max(8, rect.midX - 61))
        let options = [rect.minY - 33, rect.minY + 10, rect.maxY - 35, area.height - 36, 88]
        return options.map { CGRect(x: x, y: $0, width: 122, height: 25) }.first(where: { box in
            box.minY > 40 && area.contains(box) && !buttons.contains { $0.1.insetBy(dx: -12, dy: -12).intersects(box) }
        })
    }

    package var hintFrame: CGRect? {
        let area = screen.bounds
        let width = min(436, area.width - 20)
        let rows: [CGFloat] = [46, area.height - 53, 88]
        return rows.map { CGRect(x: (area.width - width) / 2, y: $0, width: width, height: 33) }.first(where: { box in
            area.contains(box) && badge?.insetBy(dx: -6, dy: -6).intersects(box) != true &&
                !buttons.contains { $0.1.insetBy(dx: -12, dy: -12).intersects(box) }
        })
    }

    @MainActor
    package func draw(theme: DesktopTheme, window: CGRect?, picking: Bool, instructions: Bool,
                      hover: Tap? = nil, pressed: Tap? = nil) {
        let palette = PanelPalette(theme)
        let bright = theme == .ivory ? palette.selectedText : palette.selected
        let area = screen.bounds
        let selected = picking ? window : rect
        let path = NSBezierPath(rect: area)
        if let selected { path.appendRect(selected) }
        path.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.38).setFill()
        path.fill()
        if let selected, !selected.isEmpty {
            NSColor.black.withAlphaComponent(0.76).setStroke()
            let seam = NSBezierPath(rect: selected.insetBy(dx: -1, dy: -1))
            seam.lineWidth = 3
            seam.stroke()
            bright.setStroke()
            let border = NSBezierPath(rect: selected.insetBy(dx: -0.8, dy: -0.8))
            border.lineWidth = 1.6
            border.stroke()
            if ready {
                for x in [selected.minX, selected.maxX] {
                    for y in [selected.minY, selected.maxY] {
                        Paint.fill(CGRect(x: x - 5, y: y - 5, width: 10, height: 10), .black, radius: 0)
                        Paint.fill(CGRect(x: x - 4, y: y - 4, width: 8, height: 8), bright, radius: 0)
                    }
                }
            }
            if !picking, let badge, let plan = try? screen.plan(kind, selected) {
                palette.drawPanel(badge)
                Paint.text(plan.output.description, badge, 12, palette.text, weight: .semibold, align: .center, digits: true)
            }
        }
        if ready, let first = buttons.first?.1, let last = buttons.last?.1 {
            palette.drawPanel(first.union(last).insetBy(dx: -5, dy: -5))
            for (action, box) in buttons {
                let over = hover == action, down = pressed == action
                if action == .record {
                    palette.ticket(box, title: "Record " + kind.label, symbol: "video.fill", hover: over, pressed: down)
                } else {
                    let label = action == .cancel ? "Cancel" : audio ? "Mac audio on" : "Mac audio off"
                    let (area, ink) = palette.face(box, action == .audio && audio ? .selected : .utility,
                                                   hover: over, pressed: down)
                    Paint.text(label, area, 12, ink, weight: .semibold, align: .center)
                }
            }
        }
        guard instructions && (selected == nil || ready || picking) else { return }
        let hint: String
        if picking { hint = "Click a window    ·    Space for region    ·    Esc to cancel" }
        else if ready { hint = "Drag to adjust    ·    Return to record    ·    Esc to cancel" }
        else if kind == .still { hint = "Drag for PNG    ·    Space for window    ·    Esc to cancel" }
        else if kind == .gif { hint = "Drag for GIF    ·    Up to 60 seconds    ·    Esc to cancel" }
        else { hint = "Drag for MP4    ·    Choose audio before recording    ·    Esc to cancel" }
        guard let frame = hintFrame else { return }
        palette.drawPanel(frame)
        Paint.text(hint, frame, 12, palette.text, align: .center)
    }
}
