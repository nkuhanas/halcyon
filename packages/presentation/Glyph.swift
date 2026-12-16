import CoreGraphics

enum Glyph {
    case mark, play, pause, next, replay, reset, down, left, right, plus, minus
    case search, close, laptop, screen, topology, hardware, activity, check, tree
    case split, solo, full, float, send, inspect, pauseAgent, spark, folder
}

extension Canvas {
    func icon(_ glyph: Glyph, _ bounds: CGRect, _ ink: Ink = .text) {
        let box = bounds.center(min(bounds.width, bounds.height))
        guard !box.isEmpty, paints(box) else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: box.minX, y: box.minY)
        context.scaleBy(x: box.width / 16, y: box.height / 16)
        // The damage test covers the whole glyph in view coordinates.
        // Paint all surviving primitives in the 16-point glyph space.
        Canvas(context: context, type: type, palette: palette).paintIcon(glyph, ink)
    }

    private func paintIcon(_ glyph: Glyph, _ ink: Ink) {
        func path(_ coordinates: CGFloat...) -> [CGPoint] {
            stride(from: 0, to: coordinates.count - 1, by: 2).map {
                CGPoint(x: coordinates[$0], y: coordinates[$0 + 1])
            }
        }
        func stroke(_ values: CGFloat...) {
            line(stride(from: 0, to: values.count - 1, by: 2).map {
                CGPoint(x: values[$0], y: values[$0 + 1])
            }, ink)
        }
        switch glyph {
        case .mark:
            // A folded kingfisher, in three planes.
            polygon(path(0, 2, 10, 5, 7, 11), Ink(0x86b4ff, role: .blue))
            polygon(path(7, 11, 11.8, 2.2, 16, 5.6, 12, 5.5), Ink(0xb9d9ff, role: .mint))
            polygon(path(7, 11, 9, 7.3, 1, 14.5), Ink(0x9c87ff, role: .violet))
        case .play: polygon(path(4, 2, 14, 8, 4, 14), ink)
        case .pause:
            fill(CGRect(3.5, 2, 3, 12), ink, 1)
            fill(CGRect(9.5, 2, 3, 12), ink, 1)
        case .next:
            polygon(path(3, 2, 11, 8, 3, 14), ink)
            fill(CGRect(12, 2, 2, 12), ink, 1)
        case .reset, .replay:
            context.setLineWidth(1.5)
            context.setStrokeColor(resolve(ink))
            context.addArc(center: CGPoint(x: 8, y: 8), radius: 5.7, startAngle: -2.6,
                           endAngle: 2.7, clockwise: false)
            context.strokePath()
            stroke(2.5, 1.7, 2.5, 5.6, 6.3, 5.6)
            if glyph == .replay { polygon(path(7, 5.6, 7, 10.4, 10.6, 8), ink) }
        case .down: stroke(3.8, 6, 8, 10, 12.2, 6)
        case .left: stroke(10.2, 3.5, 5.8, 8, 10.2, 12.5)
        case .right: stroke(5.8, 3.5, 10.2, 8, 5.8, 12.5)
        case .plus:
            stroke(2.4, 8, 13.6, 8)
            stroke(8, 2.4, 8, 13.6)
        case .minus: stroke(2.4, 8, 13.6, 8)
        case .close:
            stroke(3.5, 3.5, 12.5, 12.5)
            stroke(3.5, 12.5, 12.5, 3.5)
        case .search:
            outline(CGRect(1.2, 1.2, 10.5, 10.5), ink, 6, 1.6)
            stroke(10, 10, 14, 14)
        case .laptop:
            outline(CGRect(1.7, 2, 12.6, 9.8), ink, 1.6, 1.4)
            stroke(1, 13.5, 15, 13.5)
        case .screen, .topology:
            outline(CGRect(0.7, 1.6, 14.6, 10.4), ink, 1.5, 1.3)
            stroke(8, 12, 8, 14)
            stroke(5, 14, 11, 14)
            if glyph == .topology {
                stroke(6, 6.7, 10, 6.7)
                stroke(8, 4.7, 8, 8.7)
            }
        case .hardware:
            for x in [CGFloat(2.6), 8, 13.4] { dot(x, 8, 1.3, ink) }
        case .activity: stroke(1, 8, 4, 8, 6, 3, 10, 13, 12, 8, 15, 8)
        case .tree:
            stroke(8, 4, 8, 8)
            stroke(3, 11, 3, 8, 13, 8, 13, 11)
            for (x, y) in [(8, 3), (3, 12), (13, 12)] {
                fill(CGRect(CGFloat(x - 2), CGFloat(y - 2), 4, 4), ink, 1)
            }
        case .check: stroke(2, 8, 6, 12, 14, 4)
        case .split, .solo:
            outline(CGRect(1, 1.7, 14, 12.6), ink, 2.6, 1.5)
            if glyph == .split { stroke(8, 3, 8, 13) }
            else { fill(CGRect(4, 4.7, 8, 6.6), ink, 1.1) }
        case .full:
            stroke(2, 6, 2, 2, 6, 2)
            stroke(2, 10, 2, 14, 6, 14)
            stroke(10, 2, 14, 2, 14, 6)
            stroke(10, 14, 14, 14, 14, 10)
        case .float:
            stroke(3.5, 10.5, 1.5, 10.5, 1.5, 2, 11, 2, 11, 3.5)
            outline(CGRect(5, 5.3, 10.4, 9.4), ink, 1.7, 1.5)
        case .send:
            stroke(8, 2, 14, 2, 14, 8)
            stroke(3, 13, 14, 2)
        case .inspect, .pauseAgent:
            outline(CGRect(1, 1, 14, 14), ink, 8, 1.5)
            if glyph == .inspect {
                dot(8, 5.1, 1, ink)
                stroke(8, 8, 8, 11)
            } else {
                stroke(3.8, 12.2, 12.2, 3.8)
            }
        case .spark:
            polygon(path(8, 0, 10.4, 5.6, 16, 8, 10.4, 10.4, 8, 16, 5.6, 10.4, 0, 8, 5.6, 5.6), ink)
        case .folder:
            stroke(1, 13, 1, 3, 6, 3, 8, 5, 15, 5, 15, 13, 1, 13)
        }
    }
}
