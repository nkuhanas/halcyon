import AppKit
import HalcyonAppearance
import HalcyonUI

/// During tracking, draw one level above a clear target. An overlapping
/// neighbor requires relative ordering on the target's own level. In
/// particular a covered tile and a clear tile need different repairs.
package enum OutlinePlane: Equatable, Sendable {
    case relative, exposed, relativeFloat, exposedFloat

    package var rawValue: Int {
        switch self {
        case .relative: WorkspaceLayer.tiled.rawValue
        case .exposed, .relativeFloat: WorkspaceLayer.floating.rawValue
        case .exposedFloat: WorkspaceLayer.floating.rawValue + 1
        }
    }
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
            case .relative, .relativeFloat: edge.panel.order(.above, relativeTo: window)
            case .exposed, .exposedFloat: edge.panel.order(.above, relativeTo: 0)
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
