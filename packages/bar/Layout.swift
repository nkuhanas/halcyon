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
    package let style: Bank.Style?
    package let target: Destination?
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
    package let skyline: CGRect?
    package let dividers: [CGFloat]
    package let density: Int

    private struct Style {
        let size: Int
        let padding, gap, inner, outside: CGFloat
        let shorten: Bool
    }
    private static let styles: [Style] = [
        Style(size: 13, padding: 8, gap: 6, inner: 6, outside: 12, shorten: false),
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
            func append(key: Key, text: String, font: Face, ink: UInt32,
                        pad: CGFloat, height: CGFloat, target: Destination?, hint: String, state: Bank.Style? = nil) {
                // Equal slot widths keep the rail steady across both banks.
                let sample = state != nil && !style.shorten ? "20" : text
                let w = ceil(measure(sample, font)) + 2 * pad
                let rect = CGRect(x: x, y: (Self.height - height) / 2, width: w, height: height)
                items.append(Pill(key: key, frame: rect, face: font, text: text, hint: hint,
                                  color: ink, style: state, target: target))
                x += w
            }
            func module(_ kind: Module) {
                let value = values[kind] ?? .missing(kind)
                let font = Face(semibold: kind == .vpn || kind == .sleep,
                                size: style.size + (kind == .vpn ? 1 : kind == .sleep ? 2 : 0))
                append(key: .module(kind), text: style.shorten ? value.compact : value.text,
                       font: font, ink: value.color.resolve(colors), pad: style.padding, height: 22,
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
                       font: slotFace, ink: colors.subtle, pad: style.padding, height: 22,
                       target: nil, hint: "Waiting for Halcyon WM on this display")
            } else {
                x = 2
                for slot in bank.slots {
                    let fg: UInt32, detail: String
                    switch slot.style {
                    case .focused: (fg, detail) = (theme.rooftops.selectedText, "focused")
                    case .visible: (fg, detail) = (colors.crust, "visible")
                    case .occupied: (fg, detail) = (colors.lavender, "occupied")
                    case .empty: (fg, detail) = (colors.subtle, "reported empty")
                    case .unknown: (fg, detail) = (colors.subtle, "occupancy unknown")
                    case .stale: (fg, detail) = (colors.subtle, "stale · navigation paused")
                    }
                    append(key: .slot(slot.number), text: String(slot.number), font: slotFace,
                           ink: fg, pad: style.inner, height: 20,
                           target: bank.canNavigate ? .workspace(slot.number) : nil,
                           hint: "Workspace \(slot.number) · \(detail)",
                           state: slot.style)
                    x += 2
                }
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
                     hint: $0.hint, color: $0.color, style: $0.style, target: $0.target)
            }
            let cells = Array(items[..<boundary]) + positioned
            var dividers: [CGFloat] = []
            // A workspace bank reads as one unit. The cutout and its free
            // space have no hit target and never influence density.
            for i in cells.indices.dropFirst() where i != boundary {
                let a = cells[i - 1], b = cells[i]
                if a.style == nil || b.style == nil {
                    dividers.append((a.frame.maxX + b.frame.minX) * 0.5)
                }
            }
            let rightEdge = surface.notch?.left ?? rightStart
            let space = rightEdge - leftEnd - 12
            var skyline: CGRect?
            if space >= 54 {
                let width = min(84, space)
                let origin = surface.notch != nil ? rightEdge - 6 - width :
                    min(rightEdge - 6 - width, max(leftEnd + 6, (surface.bounds.width - width) / 2))
                skyline = CGRect(x: origin, y: 2, width: width, height: width * 42 / 132)
            }
            return Self(surface: surface, theme: theme, pills: cells, skyline: skyline, dividers: dividers, density: index)
        }
        return nil
    }

    package func hit(_ point: CGPoint) -> Pill? { pills.first { $0.hit.contains(point) } }

    package func damage(since old: Layout?) -> [CGRect] {
        guard let old, old.surface == surface, old.theme == theme, old.pills.count == pills.count,
              old.dividers.count == dividers.count
        else { return [CGRect(origin: .zero, size: surface.rail.size)] }
        var rects: [CGRect] = []
        for (a, b) in zip(old.pills, pills) where a != b {
            let changed = a.hit.union(b.hit).insetBy(dx: -1, dy: 0)
            if let last = rects.last, last.intersects(changed) {
                rects[rects.count - 1] = last.union(changed)
            } else { rects.append(changed) }
        }
        for (prior, next) in zip(old.dividers, dividers) where prior != next {
            rects.append(CGRect(x: min(prior, next) - 1, y: 0, width: abs(prior - next) + 2, height: Self.height))
        }
        if old.skyline != skyline {
            for frame in [old.skyline, skyline].compactMap({ $0 }) { rects.append(frame.integral) }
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
