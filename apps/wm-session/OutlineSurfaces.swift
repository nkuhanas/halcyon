import AppKit
import HalcyonAppearance
import HalcyonUI

/// The only placement operation is ordering these four owned, passive
/// panels relative to an already confirmed normal-level window.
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

    func show(_ drawing: FocusOutline, theme: DesktopTheme, above window: Int) {
        let strips = drawing.strips
        if edges.isEmpty {
            edges = strips.map { Edge($0, theme) }
        }
        for (edge, strip) in zip(edges, strips) {
            if edge.panel.frame != strip.frame { edge.panel.setFrame(strip.frame, display: false) }
            edge.view.apply(strip, theme: theme)
            edge.view.displayIfNeeded()
            // Order each of our panels immediately above the exact
            // window, behind any overlapping floats and system UI.
            edge.panel.order(.above, relativeTo: window)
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
