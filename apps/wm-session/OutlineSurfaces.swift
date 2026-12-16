import AppKit
import HalcyonAppearance
import HalcyonUI

/// A pressed app can restack all normal windows while tracking the mouse.
/// Use the first level above normal only for a clear foreground window.
/// With an overlapping neighbor, let the compositor occlude us naturally.
package enum OutlinePlane: Int, Sendable {
    case relative = 0
    case exposed = 1
}

/// Only these four owned, passive panels can change level or order.
@MainActor
final class OutlineSurfaces {
    @MainActor private struct Edge {
        let view: OutlineStrip
        let panel: SurfacePanel

        init(_ strip: FocusOutline.Strip, _ theme: DesktopTheme) {
            view = OutlineStrip(strip, theme: theme)
            panel = SurfacePanel(view, role: .decoration)
        }
    }

    private var edges = [Edge]()
    private(set) var numbers = [UInt32]()

    func show(_ drawing: FocusOutline, theme: DesktopTheme, above window: Int, plane: OutlinePlane) {
        let strips = drawing.strips
        if edges.isEmpty {
            edges = strips.map { Edge($0, theme) }
        }
        for (edge, strip) in zip(edges, strips) {
            let level = NSWindow.Level(rawValue: plane.rawValue)
            if edge.panel.level != level { edge.panel.level = level }
            if edge.panel.frame != strip.frame { edge.panel.setFrame(strip.frame, display: false) }
            edge.view.apply(strip, theme: theme)
            edge.view.displayIfNeeded()
            switch plane {
            case .relative: edge.panel.order(.above, relativeTo: window)
            case .exposed: edge.panel.order(.above, relativeTo: 0)
            }
        }
        numbers = edges.compactMap { UInt32(exactly: $0.panel.windowNumber) }
    }

    func hide() {
        for edge in edges { edge.panel.orderOut(nil) }
    }

    func close() {
        hide()
        for edge in edges { edge.panel.close() }
        edges.removeAll()
        numbers.removeAll()
    }
}
