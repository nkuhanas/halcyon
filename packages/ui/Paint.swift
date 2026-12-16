import AppKit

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

extension NSColor {
    package static func ink(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: CGFloat(hex >> 24) / 255)
    }
}

@MainActor
package enum Paint {
    package static func fill(_ frame: CGRect, _ color: NSColor, radius: CGFloat) {
        color.setFill()
        NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius).fill()
    }

    package static func text(_ title: String, _ rect: CGRect, _ size: CGFloat, _ color: NSColor,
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

    package static func icon(_ name: String, _ frame: CGRect, _ color: NSColor) {
        guard let raw = NSImage(systemSymbolName: name, accessibilityDescription: nil),
              let image = raw.withSymbolConfiguration(.init(paletteColors: [color])) else { return }
        let fit = min(frame.width / image.size.width, frame.height / image.size.height)
        let size = CGSize(width: image.size.width * fit, height: image.size.height * fit)
        image.draw(in: CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2,
                              width: size.width, height: size.height), from: .zero, operation: .sourceOver,
                   fraction: 1, respectFlipped: true, hints: nil)
    }
}
