import AppKit
import HalcyonAppearance

// The same point-based renderer serves the live NSView and private bitmaps.
// Redraw only dirty columns. Copy the translucent base so updates do not
// accumulate alpha on layers that already have pixels.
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

    package func draw(_ layout: Layout, dirty: CGRect, hover: Key? = nil, pressed: Key? = nil) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let palette = layout.theme.colors
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: dirty)
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.setBlendMode(.copy)
        context.setFillColor(color(palette.base).cgColor)
        context.fill(dirty)
        context.setBlendMode(.normal)

        func capsule(_ frame: CGRect, _ ink: UInt32) {
            let r = min(frame.height, frame.width) / 2
            color(ink).setFill()
            NSBezierPath(roundedRect: frame, xRadius: r, yRadius: r).fill()
        }
        if let bracket = layout.bracket, dirty.intersects(bracket) { capsule(bracket, palette.pill) }
        let scale = layout.surface.scale
        func snap(_ n: CGFloat) -> CGFloat { (n * scale).rounded() / scale }
        for item in layout.pills where dirty.intersects(item.hit) {
            if let bg = item.background { capsule(item.frame, bg) }
            if item.target != nil {
                if item.key == pressed { capsule(item.frame, 0x42ffffff) }
                else if item.key == hover { capsule(item.frame, 0x1fffffff) }
            }
            let metrics = size(item.text, item.face)
            let point = NSPoint(x: snap(item.frame.midX - metrics.width / 2),
                                y: snap(item.frame.midY - metrics.height / 2))
            (item.text as NSString).draw(at: point, withAttributes: [
                .font: font(item.face), .foregroundColor: color(item.color)
            ])
            if item.uncertain {
                color(palette.yellow).setFill()
                NSBezierPath(ovalIn: NSRect(x: snap(item.frame.midX - 1), y: 4, width: 2, height: 2)).fill()
            }
        }
    }
}
