import AppKit
import HalcyonAppearance

/// One path in AppKit points, sliced into four disjoint backing stores.
/// Keeping the stroke inside the window works even with zero tile gaps.
/// The center has no backing store or hit area, including on a 2x display.
package struct FocusOutline: Equatable, Sendable {
    package struct Strip: Equatable, Sendable {
        package let frame: CGRect
        // Whole rounded rectangle in this strip's local coordinates.
        package let pathBounds: CGRect
    }

    package static let thickness: CGFloat = 2
    private static let radius: CGFloat = 12
    package let frame: CGRect

    package init?(frame: CGRect) {
        guard [frame.origin.x, frame.origin.y, frame.width, frame.height].allSatisfy({
            $0.isFinite && $0.rounded() == $0 && abs($0) <= 2_000_000
        }), (48...16_384).contains(frame.size.width), (48...16_384).contains(frame.size.height)
        else { return nil }
        self.frame = frame
    }

    package var strips: [Strip] {
        let r = Self.radius, t = Self.thickness
        return [
            CGRect(x: frame.minX, y: frame.maxY - r, width: frame.width, height: r),
            CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: r),
            CGRect(x: frame.minX, y: frame.minY + r, width: t, height: frame.height - 2 * r),
            CGRect(x: frame.maxX - t, y: frame.minY + r, width: t, height: frame.height - 2 * r)
        ].map { Strip(frame: $0, pathBounds: frame.offsetBy(dx: -$0.minX, dy: -$0.minY)) }
    }

    @MainActor
    static func paint(_ box: CGRect, theme: DesktopTheme, context: CGContext) {
        let tint = theme.focusOutline
        let colors = [NSColor.ink(tint.start).cgColor, NSColor.ink(tint.end).cgColor]
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                        colors: colors as CFArray, locations: nil) else { return }
        context.saveGState()
        defer { context.restoreGState() }
        let inset = thickness / 2
        let path = CGPath(roundedRect: box.insetBy(dx: inset, dy: inset),
                          cornerWidth: radius - inset, cornerHeight: radius - inset, transform: nil)
        context.addPath(path)
        context.setLineWidth(thickness)
        context.replacePathWithStrokedPath()
        context.clip()
        context.setAlpha(238.0 / 255.0)
        // Project opposite corners onto the same 45° line in every strip.
        let extent = (box.width + box.height) / 4
        context.drawLinearGradient(gradient,
            start: CGPoint(x: box.midX - extent, y: box.midY - extent),
            end: CGPoint(x: box.midX + extent, y: box.midY + extent),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
}

@MainActor
package final class OutlineStrip: NSView {
    private var pathBounds: CGRect
    private var theme: DesktopTheme

    package init(_ strip: FocusOutline.Strip, theme: DesktopTheme) {
        pathBounds = strip.pathBounds
        self.theme = theme
        super.init(frame: CGRect(origin: .zero, size: strip.frame.size))
        clipsToBounds = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }
    override package func hitTest(_ point: NSPoint) -> NSView? { nil }

    package func apply(_ strip: FocusOutline.Strip, theme: DesktopTheme) {
        guard pathBounds != strip.pathBounds || self.theme != theme else { return }
        pathBounds = strip.pathBounds
        self.theme = theme
        needsDisplay = true
    }

    override package func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: bounds)
        if window != nil { context.clear(bounds.intersection(dirtyRect)) }
        FocusOutline.paint(pathBounds, theme: theme, context: context)
    }
}
