import AppKit
import HalcyonAppearance
import HalcyonUI

// The same point-based renderer serves the live NSView and private bitmaps.
// Redraw only dirty columns. The strip is opaque so readings have the
// same contrast regardless of wallpaper. No outline encloses a module.
@MainActor
package final class Painter {
    private var fonts: [Face: NSFont] = [:]
    private var colors: [UInt32: NSColor] = [:]
    private struct TextKey: Hashable { let text: String; let face: Face }
    private var sizes: [TextKey: NSSize] = [:]
    package var theme: DesktopTheme
    private let left, right: [Module]
    package init(theme: DesktopTheme = .standard, left: [Module] = Module.left, right: [Module] = Module.right) {
        self.theme = theme
        self.left = left
        self.right = right
    }

    private func color(_ argb: UInt32) -> NSColor {
        if let existing = colors[argb] { return existing }
        func channel(_ shift: Int) -> CGFloat { CGFloat((argb >> shift) & 255) / 255 }
        let fresh = NSColor(srgbRed: channel(16), green: channel(8), blue: channel(0), alpha: channel(24))
        colors[argb] = fresh
        return fresh
    }
    private func font(_ role: Face) -> NSFont {
        if let existing = fonts[role] { return existing }
        let size = CGFloat(role.size)
        let fresh = NSFont(name: role.semibold ? "JetBrainsMonoNF-SemiBold" : "JetBrainsMonoNF-Medium", size: size)
            ?? .monospacedSystemFont(ofSize: size, weight: role.semibold ? .semibold : .medium)
        fonts[role] = fresh
        return fresh
    }
    private func size(_ text: String, _ role: Face) -> NSSize {
        let key = TextKey(text: text, face: role)
        if let size = sizes[key] { return size }
        let result = (text as NSString).size(withAttributes: [.font: font(role)])
        if sizes.count >= 512 { sizes.removeAll(keepingCapacity: true) }
        sizes[key] = result
        return result
    }

    package func layout(_ screen: DisplayFrame, values: [Module: Value], bank: Bank) -> Layout? {
        Layout.fit(screen, values: values, bank: bank, theme: theme, left: left, right: right,
                   measure: { size($0, $1).width })
    }

    package func draw(_ layout: Layout, dirty: CGRect, hover: Key? = nil, pressed: Key? = nil, open: Key? = nil) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let palette = layout.theme.colors
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: dirty)
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.setBlendMode(.copy)
        context.setFillColor(color(palette.base | 0xff000000).cgColor)
        context.fill(dirty)
        context.setBlendMode(.normal)

        let theme = layout.theme.rooftops
        let scale = layout.surface.scale
        func snap(_ n: CGFloat) -> CGFloat { (n * scale).rounded() / scale }
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ tint: UInt32) {
            context.setFillColor(color(tint).cgColor)
            context.fill(CGRect(x: snap(x), y: snap(y), width: w, height: h))
        }
        func tip(at x: CGFloat, base: CGFloat, width: CGFloat, height: CGFloat, ink: UInt32) {
            context.setFillColor(color(ink).cgColor)
            context.move(to: CGPoint(x: x - width / 2, y: base))
            context.addLine(to: CGPoint(x: x + width / 2, y: base))
            context.addLine(to: CGPoint(x: x, y: base - height))
            context.closePath()
            context.fillPath()
        }
        box(0, 0, layout.surface.rail.width, 1, theme.line)
        for x in layout.dividers where x >= dirty.minX - 1 && x <= dirty.maxX + 1 {
            box(x - 0.5, 11, 1, 12, (theme.line & 0x00ffffff) | 0xc4000000)
        }
        if let frame = layout.skyline, dirty.intersects(frame) {
            RooftopsArt.image(.rail, theme: layout.theme)?.draw(in: frame, from: .zero, operation: .sourceOver,
                                                                fraction: 1, respectFlipped: true, hints: nil)
        }
        for item in layout.pills where dirty.intersects(item.hit) {
            let frame = item.frame, x = snap(frame.midX)
            switch item.style {
            case .focused:
                box(frame.minX + 1, 8, frame.width - 2, 20, theme.selection)
                tip(at: x, base: 8, width: 10, height: 4, ink: theme.selection)
            case .visible:
                box(frame.minX + 1, 8, frame.width - 2, 20, palette.visible)
            case .occupied:
                box(x - 1, 8, 2.5, 2.5, item.color)
            case .unknown:
                tip(at: x, base: 8, width: 5, height: 2.5, ink: palette.yellow)
                tip(at: x, base: 8, width: 5, height: -2.5, ink: palette.yellow)
            case .stale:
                for delta: CGFloat in [-5, -1, 3] { box(x + delta, 7, 2, 1, palette.subtle) }
            case .empty, nil:
                break
            }
            if item.target != nil {
                if item.key == pressed {
                    box(frame.minX, 5, frame.width, 24, (theme.selection & 0x00ffffff) | 0x30000000)
                }
                if item.key == open || item.key == hover || item.key == pressed {
                    box(frame.minX + 3, 5, max(4, frame.width - 6), item.key == pressed ? 2 : 1, theme.selection)
                    if item.key == open { tip(at: x, base: 5, width: 7, height: 3, ink: theme.selection) }
                }
            }
            let metrics = size(item.text, item.face)
            let point = NSPoint(x: snap(frame.midX - metrics.width / 2),
                                y: snap(frame.midY - metrics.height / 2) + (item.style == nil ? 0 : 1))
            (item.text as NSString).draw(at: point, withAttributes: [
                .font: font(item.face), .foregroundColor: color(item.color)
            ])
        }
    }
}
