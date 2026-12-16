import Foundation
import HalcyonAppearance

package struct Cutout: Equatable, Sendable {
    // Edges in points local to this display, including clearance.
    package let left, right: CGFloat
    package init(left: CGFloat, right: CGFloat) {
        self.left = left
        self.right = right
    }
}

package enum Key: Hashable, Sendable {
    case module(Module)
    case slot(Int)
    case bank
}

package struct Face: Hashable, Sendable {
    package let semibold: Bool
    package let size: Int
}

package struct Pill: Equatable, Sendable {
    package let key: Key
    package let frame: CGRect
    package let face: Face
    package let text, hint: String
    package let color: UInt32
    package let background: UInt32?
    package let target: Destination?
    package let uncertain: Bool
    package var hit: CGRect { CGRect(x: frame.minX, y: 0, width: frame.width, height: Layout.height) }
}

package struct DisplayFrame: Sendable, Equatable {
    package let id: UInt32
    package let bounds: CGRect
    package let scale: CGFloat
    package let notch: Cutout?
    package init(id: UInt32, bounds: CGRect, scale: CGFloat, notch: Cutout?) {
        self.id = id
        self.bounds = bounds
        self.scale = scale
        self.notch = notch
    }
    package var rail: CGRect {
        CGRect(x: bounds.minX, y: bounds.maxY - Layout.height, width: bounds.width, height: Layout.height)
    }
}

// A layout is the common input to rendering, accessibility and hit testing.
// There is no screen probing here. A panel too small to keep safe controls
// never steals presentation from the existing bar.
package struct Layout: Equatable, Sendable {
    package static let height: CGFloat = 34
    package let surface: DisplayFrame
    package let theme: DesktopTheme
    package let pills: [Pill]
    package let bracket: CGRect?
    package let density: Int

    private struct Style {
        let size: Int
        let padding, gap, inner, outside: CGFloat
        let shorten: Bool
    }
    private static let styles: [Style] = [
        Style(size: 13, padding: 8, gap: 8, inner: 7, outside: 12, shorten: false),
        Style(size: 13, padding: 6, gap: 6, inner: 5, outside: 9, shorten: false),
        Style(size: 12, padding: 5, gap: 5, inner: 4, outside: 8, shorten: true),
        Style(size: 11, padding: 3, gap: 3, inner: 3, outside: 6, shorten: true),
        Style(size: 10, padding: 2, gap: 2, inner: 2, outside: 4, shorten: true)
    ]

    package static func fit(_ surface: DisplayFrame, values: [Module: Value], bank: Bank, theme: DesktopTheme,
                            left: [Module] = Module.left, right: [Module] = Module.right,
                            measure: (String, Face) -> CGFloat) -> Self? {
        guard surface.bounds.width.isFinite, surface.bounds.width >= 300,
              surface.bounds.height >= Self.height, surface.scale > 0 else { return nil }
        let colors = theme.colors
        for (index, style) in styles.enumerated() {
            var x = style.outside
            var items: [Pill] = []
            var group: CGRect?
            func append(key: Key, text: String, font: Face, ink: UInt32, fill: UInt32?,
                        pad: CGFloat, height: CGFloat, target: Destination?, hint: String, uncertain: Bool = false) {
                let w = ceil(measure(text, font)) + 2 * pad
                let rect = CGRect(x: x, y: (Self.height - height) / 2, width: w, height: height)
                items.append(Pill(key: key, frame: rect, face: font, text: text, hint: hint,
                                  color: ink, background: fill, target: target, uncertain: uncertain))
                x += w
            }
            func module(_ kind: Module) {
                let value = values[kind] ?? .missing(kind)
                let font = Face(semibold: kind == .vpn || kind == .sleep,
                                size: style.size + (kind == .vpn ? 1 : kind == .sleep ? 2 : 0))
                append(key: .module(kind), text: style.shorten ? value.compact : value.text,
                       font: font, ink: value.color.resolve(colors), fill: colors.pill, pad: style.padding, height: 22,
                       target: value.target, hint: value.hint)
                x += style.gap
            }
            for key in left { module(key) }
            let leftEnd = x - style.gap
            let boundary = items.count
            let slotFace = Face(semibold: true, size: style.size)
            x = 0
            if bank.slots.isEmpty {
                append(key: .bank, text: style.shorten ? "WS ?" : "Workspaces unavailable",
                       font: slotFace, ink: colors.subtle, fill: colors.pill, pad: style.padding, height: 22,
                       target: nil, hint: "Waiting for Halcyon WM on this display")
            } else {
                x = 2
                for slot in bank.slots {
                    let fg: UInt32, bg: UInt32?, detail: String
                    switch slot.style {
                    case .focused: (fg, bg, detail) = (colors.crust, colors.blue, "focused")
                    case .visible: (fg, bg, detail) = (colors.crust, colors.visible, "visible")
                    case .occupied: (fg, bg, detail) = (colors.lavender, colors.occupied, "occupied")
                    case .empty: (fg, bg, detail) = (colors.dim, nil, "reported empty")
                    case .unknown: (fg, bg, detail) = (colors.subtle, nil, "occupancy unknown")
                    case .stale: (fg, bg, detail) = (colors.dim, nil, "stale · navigation paused")
                    }
                    append(key: .slot(slot.number), text: String(slot.number), font: slotFace,
                           ink: fg, fill: bg, pad: style.inner, height: 18,
                           target: bank.canNavigate ? .workspace(slot.number) : nil,
                           hint: "Workspace \(slot.number) · \(detail)",
                           uncertain: slot.style == .unknown || slot.style == .stale)
                    x += 2
                }
                group = CGRect(x: 0, y: 6, width: x, height: 22)
            }
            x += style.gap
            for key in right { module(key) }
            let rightStart = surface.bounds.width - (x - style.gap) - style.outside - style.gap
            guard rightStart >= leftEnd + style.gap else { continue }
            if let notch = surface.notch {
                guard leftEnd <= notch.left, rightStart >= notch.right else { continue }
            }
            let positioned = items[boundary...].map {
                Pill(key: $0.key, frame: $0.frame.offsetBy(dx: rightStart, dy: 0), face: $0.face, text: $0.text,
                     hint: $0.hint, color: $0.color, background: $0.background,
                     target: $0.target, uncertain: $0.uncertain)
            }
            return Self(surface: surface, theme: theme, pills: Array(items[..<boundary]) + positioned,
                        bracket: group?.offsetBy(dx: rightStart, dy: 0), density: index)
        }
        return nil
    }

    package func hit(_ point: CGPoint) -> Pill? { pills.first { $0.hit.contains(point) } }

    package func damage(since old: Layout?) -> [CGRect] {
        guard let old, old.surface == surface, old.theme == theme, old.bracket == bracket, old.pills.count == pills.count
        else { return [CGRect(origin: .zero, size: surface.rail.size)] }
        var rects: [CGRect] = []
        for (a, b) in zip(old.pills, pills) where a != b {
            let changed = a.hit.union(b.hit).insetBy(dx: -1, dy: 0)
            if let last = rects.last, last.intersects(changed) {
                rects[rects.count - 1] = last.union(changed)
            } else { rects.append(changed) }
        }
        return rects
    }
}

package struct Gesture: Sendable {
    let display: DisplayFrame
    let rect: CGRect
    let generation: UInt64
    let destination: Destination

    package init?(in layout: Layout, at point: CGPoint, generation: UInt64) {
        guard let pill = layout.hit(point), let destination = pill.target else { return nil }
        display = layout.surface
        rect = pill.hit
        self.generation = generation
        self.destination = destination
    }

    package func stillValid(in layout: Layout, generation: UInt64) -> Bool {
        self.generation == generation && display == layout.surface &&
            layout.pills.contains { $0.hit == rect && $0.target == destination }
    }

    package func release(in layout: Layout, at point: CGPoint, generation: UInt64) -> Destination? {
        guard self.generation == generation, display == layout.surface,
              let pill = layout.hit(point), pill.hit == rect, pill.target == destination else { return nil }
        return destination
    }
}
