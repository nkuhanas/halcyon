import AppKit
import HalcyonUI
import CaptureMedia
import HalcyonAppearance

package enum CardAction: Hashable {
    case start(CaptureKind), allow, settings, close, stop, details, copyPath, markdown, open, edit, reveal, copyPNG
}

package enum Card {
    case launch
    case permission(requested: Bool)
    case working(String)
    case message(title: String, detail: String)
    case recording(kind: CaptureKind, elapsed: Int, detail: String, expanded: Bool)
    case saved(title: String, detail: String, preview: CGImage?, format: String)

    package var size: CGSize {
        switch self {
        case .launch: CGSize(width: 426, height: 166)
        case .permission: CGSize(width: 432, height: 136)
        case .working: CGSize(width: 234, height: 38)
        case .message: CGSize(width: 432, height: 83)
        case let .recording(_, _, _, expanded): expanded ? CGSize(width: 304, height: 70) : CGSize(width: 210, height: 38)
        case .saved: CGSize(width: (buttonRow.last?.rect.maxX ?? 0) + 15, height: 131)
        }
    }

    package var dragTarget: CGRect? {
        if case .saved = self { return CGRect(x: 14, y: 49, width: 76, height: 67) }
        return nil
    }

    package struct Button {
        package let action: CardAction
        package let rect: CGRect
        package let title, icon: String
        package let accessibility: String
        init(_ action: CardAction, _ rect: CGRect, _ title: String, _ icon: String = "", help: String? = nil) {
            self.action = action
            self.rect = rect
            self.title = title
            self.icon = icon
            self.accessibility = help ?? title
        }
    }

    package var buttons: [Button] {
        let close = Button(.close, CGRect(x: size.width - 39, y: 5, width: 28, height: 26),
                           "", "xmark", help: "Dismiss")
        switch self {
        case .launch:
            return [close] + ModeRail.modes.enumerated().map { index, item in
                Button(.start(item.0), ModeRail.box(index), item.0.label, item.1)
            }
        case .permission(let requested):
            var actions = [close, Button(requested ? .settings : .allow, CGRect(x: 20, y: 94, width: 200, height: 29),
                                  requested ? "Open System Settings" : "Allow Screen Recording")]
            if !requested {
                actions.append(Button(.settings, CGRect(x: 231, y: 94, width: 128, height: 29), "Settings…"))
            }
            return actions
        case .working: return []
        case .message: return [close]
        case .recording(let kind, let seconds, _, let expanded):
            let minutes = seconds / 60
            let time = minutes >= 60 ? String(format: "%d:%02d:%02d", minutes / 60, minutes % 60, seconds % 60)
                                     : String(format: "%02d:%02d", minutes, seconds % 60)
            return [
                Button(.details, CGRect(x: 9, y: 4, width: size.width - 94, height: 29),
                       "\(kind.label)  \(time)", expanded ? "chevron.up" : "chevron.down",
                       help: "Recording details, \(time)"),
                Button(.stop, CGRect(x: size.width - 80, y: 5, width: 71, height: 26), "Stop",
                       "stop.fill", help: "Stop and save recording")]
        case .saved: return [close] + buttonRow
        }
    }

    /// One row along the saved card, which is as wide as its format's actions.
    private var buttonRow: [Button] {
        guard case .saved(_, _, _, let format) = self else { return [] }
        var items: [(CardAction, CGFloat, String, String, String?)] = []
        switch format {
        case "png": items.append((.edit, 66, "Edit", "pencil", "Draw on or redact a copy"))
        case "mp4": items.append((.edit, 66, "Trim", "scissors", "Trim the start and end of a copy"))
        default: break
        }
        items += [(.copyPath, 80, "Copy path", "", nil), (.markdown, 82, "Markdown", "", "Copy local Markdown link"),
                  (.open, 52, "Open", "", nil), (.reveal, 64, "Yazi", "folder", "Reveal the saved capture in Yazi")]
        if format == "png" { items.append((.copyPNG, 68, "Copy", "doc.on.doc", "Copy image")) }
        var x: CGFloat = 103
        return items.map { action, width, title, icon, help in
            defer { x += width + 6 }
            return Button(action, CGRect(x: x, y: 87, width: width, height: 28), title, icon, help: help)
        }
    }
}

/// One anchor per hit target, shared by offscreen paint, pointer movement,
/// keyboard navigation and the animated selector. No step can start a capture.
package struct ModeRail {
    static let modes: [(CaptureKind, String)] = [
        (.still, "viewfinder"), (.full, "display"), (.video, "video"), (.gif, "rectangle.stack")
    ]
    package private(set) var current: CaptureKind = .still
    package init() {}

    static func box(_ index: Int) -> CGRect {
        CGRect(x: 17 + 100 * index, y: 47, width: 92, height: 61)
    }
    private var index: Int { Self.modes.firstIndex { $0.0 == current } ?? 0 }
    package var marker: CGRect {
        let button = Self.box(index)
        return CGRect(x: button.midX - 12, y: button.maxY + 1, width: 24, height: 24)
    }
    package mutating func step(right: Bool) {
        let count = Self.modes.count
        current = Self.modes[(index + (right ? 1 : count - 1)) % count].0
    }
    package mutating func select(_ kind: CaptureKind) { current = kind }

    var hint: String {
        switch current {
        case .still: "Drag for PNG or press Space for a window. Saves and copies."
        case .full: "Save and copy the display under the pointer."
        case .video: "Select a region, then choose Mac audio before recording."
        case .gif: "Drag a region for a silent GIF of up to 60 seconds."
        }
    }
}

extension Card {
    /// A live chooser has a single decorative child. Detached renderers draw
    /// that same shape inline, without requiring a window or a display link.
    @MainActor
    package func draw(theme: DesktopTheme, attached: Bool, hover: CardAction? = nil,
                      pressed: CardAction? = nil, rail: ModeRail = ModeRail(), inlineMarker: Bool = true) {
        let p = PanelPalette(theme)
        let rect = CGRect(origin: .zero, size: size)
        p.drawPanel(rect)
        switch self {
        case .launch:
            p.band(rect, title: "Capture", icon: "viewfinder")
            if inlineMarker {
                SelectorMark.draw(in: rail.marker, toward: .up, theme: theme)
            }
            Paint.text(rail.hint, CGRect(x: 10, y: 133, width: 406, height: 24), 12, p.muted, align: .center)
        case .permission(let requested):
            p.band(rect, title: "Screen recording", icon: "lock", stripe: p.warning)
            Paint.text("Enable Screen & System Audio Recording for this app.",
                       CGRect(x: 20, y: 42, width: 397, height: 21), 13, p.text)
            Paint.text(requested ? "Quit and retry your shortcut after granting access."
                                 : "Nothing will be captured until you try again.",
                       CGRect(x: 20, y: 62, width: 397, height: 21), 12, p.muted)
        case .working(let status):
            Paint.text(status, rect, 13, p.selected, weight: .semibold, align: .center)
        case .message(let title, let detail):
            p.band(rect, title: title, icon: "info.circle")
            Paint.text(detail, CGRect(x: 17, y: 45, width: 400, height: 25), 12, p.text)
        case .recording(_, _, let detail, let expanded):
            if attached {
                NSColor.ink(theme.rooftops.header).setFill()
                CGRect(x: rect.midX - 105, y: 0, width: 210, height: 2).fill()
            }
            if expanded {
                p.line.setFill()
                CGRect(x: 15, y: 35, width: rect.width - 30, height: 1).fill()
                Paint.text(detail, CGRect(x: 16, y: 40, width: 272, height: 23), 12, p.muted)
            }
        case .saved(let title, let detail, let image, _):
            p.band(rect, title: title, icon: "checkmark.square", stripe: .ink(theme.colors.green))
            if let target = dragTarget {
                Paint.fill(target, p.track, radius: 0)
                if let image {
                    let ratio = min(target.width / CGFloat(image.width), target.height / CGFloat(image.height))
                    let w = CGFloat(image.width) * ratio, h = CGFloat(image.height) * ratio
                    let content = CGRect(x: target.midX - w / 2, y: target.midY - h / 2, width: w, height: h)
                    NSImage(cgImage: image, size: .zero).draw(in: content, from: .zero, operation: .sourceOver,
                        fraction: 1, respectFlipped: true, hints: nil)
                }
            }
            Paint.text(detail, CGRect(x: 103, y: 49, width: 315, height: 26), 12.5, p.text)
        }
        for b in buttons {
            let highlighted = hover == b.action, down = pressed == b.action
            let box = b.rect
            switch b.action {
            case .start(let kind):
                let (area, ink) = p.face(box, rail.current == kind ? .selected : .choice,
                                         hover: highlighted, pressed: down)
                Paint.icon(b.icon, CGRect(x: area.midX - 12, y: area.minY + 8, width: 24, height: 21), ink)
                Paint.text(b.title, CGRect(x: area.minX, y: area.minY + 30, width: area.width, height: 22),
                           13, ink, weight: .semibold, align: .center)
            case .details:
                let hue = NSColor.ink(theme.rooftops.stop)
                Paint.fill(CGRect(x: box.minX + 4, y: box.midY - 3.5, width: 7, height: 7), hue, radius: 3.5)
                Paint.text(b.title, box.insetBy(dx: 16, dy: 0), 12, p.text, weight: .semibold, digits: true)
                Paint.icon(b.icon, CGRect(x: box.maxX - 12, y: box.midY - 5, width: 10, height: 10), p.muted)
                if highlighted { p.selected.setFill(); CGRect(x: box.minX, y: box.maxY, width: box.width, height: 1).fill() }
            case .close:
                let (area, ink) = p.face(box, hover: highlighted, pressed: down)
                Paint.icon(b.icon, area.insetBy(dx: 8, dy: 7), ink)
            case .stop:
                p.ticket(box, title: b.title, stop: true, symbol: b.icon, hover: highlighted, pressed: down)
            case .allow:
                p.ticket(box, title: b.title, hover: highlighted, pressed: down)
            default:
                let (area, ink) = p.face(box, hover: highlighted, pressed: down)
                let gap: CGFloat = b.icon.isEmpty ? 0 : 15
                if gap > 0 {
                    Paint.icon(b.icon, CGRect(x: area.minX + 9, y: area.midY - 5, width: 10, height: 10), ink)
                }
                Paint.text(b.title, area.offsetBy(dx: gap / 2, dy: 0), 12, ink, weight: .semibold, align: .center)
            }
        }
    }
}
