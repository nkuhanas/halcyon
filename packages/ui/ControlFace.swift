import AppKit

/// A control's role is independent of its interaction state. Keep the
/// whole hit box fixed during the one-point optical press.
package enum ControlFace {
    case utility, choice, selected, primary, stop, destructive

    var folded: Bool { self == .primary || self == .stop }
}

extension PanelPalette {
    /// Returns the label area and foreground for both native buttons and
    /// the controls painted by Capture. All coordinates are flipped.
    package func face(_ bounds: CGRect, _ role: ControlFace = .utility, hover: Bool = false,
                      pressed: Bool = false, enabled: Bool = true) -> (box: CGRect, ink: NSColor) {
        let tokens = theme.rooftops
        let small = bounds.height < 30
        let travel: CGFloat = small ? 1 : 2
        let margin: CGFloat = 0.5
        let top = bounds.insetBy(dx: margin, dy: margin).divided(atDistance: bounds.height - 1 - travel,
                                                               from: .minYEdge).slice
        let button = top.offsetBy(dx: 0, dy: pressed && enabled ? travel : 0)
        let ink: NSColor
        var fill: NSColor, rim: NSColor = .ink(tokens.edge)
        let depth = NSColor.ink(tokens.depth)
        switch role {
        case .utility:
            ink = text
            fill = .ink(tokens.face)
        case .choice:
            ink = text
            fill = .ink(tokens.soft)
        case .primary, .selected:
            ink = selectedText
            fill = selected
            rim = selected
        case .stop:
            ink = .ink(tokens.stopText)
            fill = .ink(tokens.stop)
            rim = fill
        case .destructive:
            ink = .ink(tokens.stop)
            fill = surface.blended(withFraction: 0.085, of: ink) ?? destructive
            rim = ink
        }
        func edge(_ box: CGRect) -> NSBezierPath {
            let bevel: CGFloat = small ? 2 : 3
            let path = NSBezierPath()
            path.move(to: CGPoint(x: box.minX + bevel, y: box.minY))
            path.line(to: CGPoint(x: box.maxX - (role.folded ? 0 : bevel), y: box.minY))
            if role.folded {
                path.line(to: CGPoint(x: box.maxX - 5, y: box.midY))
                path.line(to: CGPoint(x: box.maxX, y: box.maxY))
            } else {
                path.line(to: CGPoint(x: box.maxX, y: box.minY + bevel))
                path.line(to: CGPoint(x: box.maxX, y: box.maxY - bevel))
                path.line(to: CGPoint(x: box.maxX - bevel, y: box.maxY))
            }
            path.line(to: CGPoint(x: box.minX + bevel, y: box.maxY))
            path.line(to: CGPoint(x: box.minX, y: box.maxY - bevel))
            path.line(to: CGPoint(x: box.minX, y: box.minY + bevel))
            path.close()
            path.lineJoinStyle = .round
            return path
        }
        let shape = edge(button)
        guard enabled else {
            track.withAlphaComponent(0.46).setFill()
            shape.fill()
            line.setStroke()
            shape.stroke()
            return (button, muted)
        }
        if !pressed {
            depth.setFill()
            edge(top.offsetBy(dx: 0, dy: travel)).fill()
        }
        if pressed {
            fill = fill.blended(withFraction: 0.12, of: ink) ?? fill
        } else if hover {
            // Inverted Ivory labels already sit on dark ink. Preserve
            // their contrast during hover and reserve the stronger highlight
            // for the unselected paper faces.
            let paper = !role.folded && role != .selected
            let amount: CGFloat = theme == .ivory && paper ? 0.46 : 0.10
            fill = fill.blended(withFraction: amount, of: .white) ?? fill
            if !role.folded && role != .destructive { rim = selected }
        }
        fill.setFill()
        shape.fill()
        rim.setStroke()
        shape.stroke()
        if role.folded || role == .selected {
            ink.withAlphaComponent(role.folded ? 0.77 : 0.46).setStroke()
            edge(button.insetBy(dx: 2, dy: 2)).stroke()
        } else {
            (pressed ? depth : NSColor.ink(tokens.bevel)).withAlphaComponent(0.7).setFill()
            CGRect(x: button.minX + 3.5, y: button.minY + 1, width: button.width - 7, height: 1).fill()
        }
        if role == .destructive {
            ink.setStroke()
            for d: CGFloat in [5, 8] {
                NSBezierPath.strokeLine(from: CGPoint(x: button.maxX - d, y: button.maxY - 3),
                                        to: CGPoint(x: button.maxX - d + 2, y: button.maxY - 7))
            }
        }
        return (button, ink)
    }

    package func ticket(_ frame: CGRect, title: String, stop: Bool = false, symbol: String? = nil,
                        hover: Bool = false, pressed: Bool = false) {
        let (box, ink) = face(frame, stop ? .stop : .primary, hover: hover, pressed: pressed)
        let tab: CGFloat = symbol == nil ? 12 : box.width < 90 ? 20 : 27
        if let symbol {
            Paint.icon(symbol, CGRect(x: box.minX + tab / 2 - 5, y: box.midY - 5, width: 10, height: 10), ink)
        }
        ink.withAlphaComponent(0.83).setFill()
        for y in stride(from: box.minY + 4, to: box.maxY - 4, by: 3.5) {
            CGRect(x: box.minX + tab, y: y, width: 1, height: 1.6).fill()
        }
        Paint.text(title, box.divided(atDistance: tab, from: .minXEdge).remainder
            .divided(atDistance: 5, from: .maxXEdge).remainder, 12.5, ink, weight: .semibold, align: .center)
    }

    package func stripes(at point: CGPoint, tint: NSColor) {
        tint.setStroke()
        for i in 0..<3 {
            let x = point.x + 4 * CGFloat(i)
            NSBezierPath.strokeLine(from: CGPoint(x: x, y: point.y), to: CGPoint(x: x + 3.5, y: point.y - 6))
        }
    }
}
