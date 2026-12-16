import AppKit
import CaptureMedia
import HalcyonAppearance

/// The top edge of the attached panel meets the bottom of the camera housing.
/// The active area is entirely below the rail, even for wide result cards.
package struct IslandAnchor: Equatable {
    package let center, top: CGFloat
    package let attached: Bool
    private let frame: CGRect

    package init(screen: CGRect, inset: CGFloat, left: CGRect?, right: CGRect?) {
        frame = screen
        if inset > 0, let left, let right, left.maxX < right.minX,
           screen.contains(left), screen.contains(right) {
            center = (left.maxX + right.minX) / 2
            attached = true
        } else {
            center = screen.midX
            attached = false
        }
        top = screen.maxY - max(34, inset) - (attached ? 0 : 9)
    }

    package func place(_ size: CGSize) -> CGRect {
        let x = min(frame.maxX - size.width, max(frame.minX, center - size.width / 2))
        return CGRect(x: x.rounded(), y: top - size.height, width: size.width, height: size.height)
    }
}

package enum CardAction: Hashable {
    case start(CaptureKind), allow, settings, close, stop, details, copyPath, markdown, open, copyPNG
}

package enum Card {
    case launch
    case permission(requested: Bool)
    case working(String)
    case message(title: String, detail: String)
    case recording(kind: CaptureKind, elapsed: Int, detail: String, expanded: Bool)
    case saved(title: String, detail: String, preview: CGImage?, png: Bool)

    package var size: CGSize {
        switch self {
        case .launch: CGSize(width: 426, height: 150)
        case .permission: CGSize(width: 432, height: 130)
        case .working: CGSize(width: 234, height: 38)
        case .message: CGSize(width: 432, height: 76)
        case let .recording(_, _, _, expanded): expanded ? CGSize(width: 304, height: 70) : CGSize(width: 210, height: 38)
        case .saved: CGSize(width: 434, height: 102)
        }
    }

    package var dragTarget: CGRect? {
        if case .saved = self { return CGRect(x: 14, y: 15, width: 76, height: 71) }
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
        let close = Button(.close, CGRect(x: size.width - 40, y: 9, width: 30, height: 28),
                           "", "xmark", help: "Dismiss")
        switch self {
        case .launch:
            let modes: [(CaptureKind, String)] = [(.still, "viewfinder"), (.full, "display"),
                                                (.video, "video"), (.gif, "rectangle.stack")]
            return [close] + modes.enumerated().map { index, item in
                Button(.start(item.0), CGRect(x: 17 + 100 * index, y: 54, width: 92, height: 60), item.0.label, item.1)
            }
        case .permission(let requested):
            var actions = [close, Button(requested ? .settings : .allow, CGRect(x: 20, y: 86, width: 200, height: 29),
                                  requested ? "Open System Settings" : "Allow Screen Recording")]
            if !requested {
                actions.append(Button(.settings, CGRect(x: 231, y: 86, width: 128, height: 29), "Settings…"))
            }
            return actions
        case .working: return []
        case .message: return [close]
        case .recording(let kind, let seconds, _, let expanded):
            let minutes = seconds / 60
            let time = minutes >= 60 ? String(format: "%d:%02d:%02d", minutes / 60, minutes % 60, seconds % 60)
                                     : String(format: "%02d:%02d", minutes, seconds % 60)
            return [
                Button(.details, CGRect(x: 9, y: 4, width: size.width - 88, height: 29),
                       "\(kind.label)  \(time)", expanded ? "chevron.up" : "chevron.down",
                       help: "Recording details, \(time)"),
                Button(.stop, CGRect(x: size.width - 73, y: 5, width: 62, height: 26), "Stop",
                       "stop.fill", help: "Stop and save recording")]
        case .saved(_, _, _, let png):
            var result = [close,
                Button(.copyPath, CGRect(x: 103, y: 60, width: 83, height: 28), "Copy path"),
                Button(.markdown, CGRect(x: 192, y: 60, width: 85, height: 28), "Markdown", help: "Copy local Markdown link"),
                Button(.open, CGRect(x: 283, y: 60, width: 58, height: 28), "Open")]
            if png {
                result.append(Button(.copyPNG, CGRect(x: 347, y: 60, width: 72, height: 28), "Copy", "doc.on.doc",
                                     help: "Copy image"))
            }
            return result
        }
    }
}

extension NSColor {
    static func ink(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: CGFloat(hex >> 24) / 255)
    }
}

@MainActor
enum Paint {
    static func fill(_ frame: CGRect, _ color: NSColor, radius: CGFloat) {
        color.setFill()
        NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius).fill()
    }

    static func text(_ title: String, _ rect: CGRect, _ size: CGFloat, _ color: NSColor,
                     weight: NSFont.Weight = .medium, align: NSTextAlignment = .left, digits: Bool = false) {
        let font = digits ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
                          : NSFont.systemFont(ofSize: size, weight: weight)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = align
        let y = rect.midY - ceil(font.ascender - font.descender) / 2
        (title as NSString).draw(in: CGRect(x: rect.minX, y: y.rounded(), width: rect.width, height: rect.height),
                                  withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }

    static func icon(_ name: String, _ frame: CGRect, _ color: NSColor) {
        guard let raw = NSImage(systemSymbolName: name, accessibilityDescription: nil),
              let image = raw.withSymbolConfiguration(.init(paletteColors: [color])) else { return }
        let fit = min(frame.width / image.size.width, frame.height / image.size.height)
        let size = CGSize(width: image.size.width * fit, height: image.size.height * fit)
        image.draw(in: CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2,
                              width: size.width, height: size.height), from: .zero, operation: .sourceOver,
                   fraction: 1, respectFlipped: true, hints: nil)
    }
}

extension Card {
    /// Shared by the live view and the offscreen compatibility checks.
    @MainActor
    package func draw(theme: DesktopTheme, attached: Bool, hover: CardAction? = nil) {
        let colors = theme.colors
        let fg = NSColor.ink(colors.text), muted = NSColor.ink(colors.subtle)
        let accent = NSColor.ink(colors.green), red = NSColor.ink(colors.red)
        let rect = CGRect(origin: .zero, size: size)
        let base: NSColor = attached ? .black : .ink(colors.crust)
        Paint.fill(rect, base, radius: 17)
        if attached {
            let neck = min(210, size.width)
            base.setFill()
            CGRect(x: (size.width - neck) / 2, y: 0, width: neck, height: 17).fill()
        }
        switch self {
        case .launch:
            Paint.icon("viewfinder", CGRect(x: 19, y: 13, width: 24, height: 24), accent)
            Paint.text("Halcyon Capture", CGRect(x: 51, y: 9, width: 300, height: 32), 16, fg, weight: .semibold)
            Paint.text("PNG saves and copies  ·  Drag for a region or press Space for a window",
                       CGRect(x: 10, y: 116, width: 406, height: 26), 11, muted, align: .center)
        case .permission(let requested):
            Paint.text("Allow Halcyon Capture", CGRect(x: 20, y: 9, width: 355, height: 27), 16, fg, weight: .semibold)
            Paint.text("Enable Screen & System Audio Recording for this app.", CGRect(x: 20, y: 37, width: 397, height: 21), 13, muted)
            Paint.text(requested ? "Quit and retry your shortcut after granting access."
                                 : "Nothing will be captured until you try again.",
                       CGRect(x: 20, y: 56, width: 397, height: 21), 13, muted)
        case .working(let status):
            Paint.text(status, rect, 13, accent, weight: .semibold, align: .center)
        case .message(let title, let detail):
            Paint.text(title, CGRect(x: 17, y: 10, width: 368, height: 24), 15, fg, weight: .semibold)
            Paint.text(detail, CGRect(x: 17, y: 36, width: 400, height: 24), 12, muted)
        case .recording(_, _, let detail, let expanded):
            if expanded { Paint.text(detail, CGRect(x: 20, y: 37, width: 264, height: 24), 12, muted) }
        case .saved(let title, let detail, let image, _):
            if let target = dragTarget {
                Paint.fill(target, .ink(colors.occupied), radius: 9)
                if let image {
                    let ratio = min(target.width / CGFloat(image.width), target.height / CGFloat(image.height))
                    let w = CGFloat(image.width) * ratio, h = CGFloat(image.height) * ratio
                    let content = CGRect(x: target.midX - w / 2, y: target.midY - h / 2, width: w, height: h)
                    NSGraphicsContext.saveGraphicsState()
                    NSBezierPath(roundedRect: target, xRadius: 9, yRadius: 9).addClip()
                    NSImage(cgImage: image, size: .zero).draw(in: content, from: .zero, operation: .sourceOver,
                        fraction: 1, respectFlipped: true, hints: nil)
                    NSGraphicsContext.restoreGraphicsState()
                }
            }
            Paint.text(title, CGRect(x: 103, y: 9, width: 282, height: 25), 14, accent, weight: .semibold)
            Paint.text(detail, CGRect(x: 103, y: 31, width: 310, height: 23), 12, muted)
        }
        for b in buttons {
            let highlighted = hover == b.action
            let bg = NSColor.ink(highlighted ? colors.hover : colors.occupied).withAlphaComponent(highlighted ? 1 : 0.67)
            let box = b.rect
            switch b.action {
            case .start:
                Paint.fill(box, bg, radius: 11)
                Paint.icon(b.icon, CGRect(x: box.midX - 12, y: box.minY + 8, width: 24, height: 21), accent)
                Paint.text(b.title, box.offsetBy(dx: 0, dy: 14), 12, fg, weight: .semibold, align: .center)
            case .details:
                Paint.fill(CGRect(x: box.minX + 6, y: box.midY - 4, width: 8, height: 8), red, radius: 4)
                Paint.text(b.title, box.insetBy(dx: 20, dy: 0), 12, fg, weight: .semibold, digits: true)
                Paint.icon(b.icon, CGRect(x: box.maxX - 16, y: box.midY - 5, width: 10, height: 10), muted)
            case .close:
                if highlighted { Paint.fill(box, bg, radius: 10) }
                Paint.icon(b.icon, box.insetBy(dx: 9, dy: 8), muted)
            default:
                let stop = b.action == .stop
                Paint.fill(box, stop && !highlighted ? .ink(colors.dangerFill) : bg, radius: 9)
                let color = stop ? red : fg
                let gap: CGFloat = b.icon.isEmpty ? 0 : 15
                if gap > 0 {
                    Paint.icon(b.icon, CGRect(x: box.minX + 9, y: box.midY - 5, width: 10, height: 10), color)
                }
                Paint.text(b.title, box.offsetBy(dx: gap / 2, dy: 0), 12, color, weight: .semibold, align: .center)
            }
        }
    }
}
