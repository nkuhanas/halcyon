import AppKit

// Small sRGB backing store at the attached display's native scale. Hand
// Core Animation an immutable image instead of opening a window drawing
// context for every change. There is exactly one mutable strip per display.
@MainActor
package final class Backing {
    private let bitmap: CGContext
    private let graphics: NSGraphicsContext
    private let display: DisplayFrame
    private let bounds: CGRect
    private var pending: CGRect

    package init?(_ screen: DisplayFrame) {
        let bounds = CGRect(origin: .zero, size: screen.rail.size)
        let width = ceil(bounds.width * screen.scale)
        let height = ceil(bounds.height * screen.scale)
        guard screen.scale.isFinite, (1...4).contains(screen.scale),
              (1...16_384).contains(width), (1...136).contains(height),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(width), height: Int(height),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: screen.scale, y: screen.scale)
        self.display = screen
        self.bounds = bounds
        self.pending = bounds
        bitmap = context
        graphics = NSGraphicsContext(cgContext: context, flipped: false)
    }

    // Coalesce even if a surface is temporarily occluded. Dirty state and
    // copied pixels are both bounded by the dimensions of this strip.
    package func invalidate(_ area: CGRect) {
        pending = pending.union(bounds.intersection(area.integral))
    }

    package var needsPaint: Bool { !pending.isNull }

    package func image(_ scene: Layout, painter: Painter, hover: Key? = nil,
                       open: Key? = nil, pressed: Key? = nil) -> CGImage? {
        guard display == scene.surface else { return nil }
        if needsPaint {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphics
            painter.draw(scene, dirty: pending, hover: hover, pressed: pressed, open: open)
            NSGraphicsContext.restoreGraphicsState()
            pending = .null
        }
        return bitmap.makeImage()
    }
}
