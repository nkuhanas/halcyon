import CaptureMedia
import CoreGraphics

package enum MarkTool: CaseIterable, Sendable { case pen, arrow, box, oval, redact, crop }

/// Fixed colors. A mark is part of the picture, so it never follows the desktop theme.
package enum Ink: CaseIterable, Sendable {
    case red, amber, green, blue, white, black

    package var color: CGColor {
        let (r, g, b): (CGFloat, CGFloat, CGFloat) = switch self {
        case .red: (0.96, 0.23, 0.27)
        case .amber: (1, 0.76, 0.16)
        case .green: (0.15, 0.78, 0.50)
        case .blue: (0.16, 0.55, 0.98)
        case .white: (1, 1, 1)
        case .black: (0.07, 0.07, 0.09)
        }
        return CGColor(srgbRed: r, green: g, blue: b, alpha: 1)
    }
}

/// Points are image pixels from the top left.
package struct Mark: Equatable, Sendable {
    package let tool: MarkTool
    package let ink: Ink
    package let width: CGFloat
    package private(set) var points: [CGPoint]

    package init(_ tool: MarkTool, ink: Ink = .red, width: CGFloat = 4, at point: CGPoint) {
        self.tool = tool
        self.ink = ink
        self.width = width
        points = [point]
    }

    package mutating func drag(to point: CGPoint) {
        if tool == .pen || points.count == 1 { points.append(point) } else { points[1] = point }
    }

    var frame: CGRect {
        CGRect(x: points[0].x, y: points[0].y, width: points[points.count - 1].x - points[0].x,
               height: points[points.count - 1].y - points[0].y).standardized
    }

    /// A click with a shape tool leaves nothing. A click with the pen leaves a dot.
    package var visible: Bool {
        switch tool {
        case .pen: true
        case .arrow: hypot(frame.width, frame.height) >= width * 2
        case .box, .oval, .redact, .crop: frame.width >= 2 && frame.height >= 2
        }
    }

    package func draw(in context: CGContext) {
        // A crop decides what is shown and saved, not what is drawn.
        guard tool != .crop else { return }
        context.saveGState()
        defer { context.restoreGState() }
        if tool == .redact {
            // Whole pixels, fully opaque. Nothing underneath can show through an edge.
            context.setShouldAntialias(false)
            context.setBlendMode(.copy)
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            context.fill(frame.integral)
            return
        }
        context.setStrokeColor(ink.color)
        context.setFillColor(ink.color)
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        let last = points[points.count - 1]
        switch tool {
        case .pen:
            context.move(to: points[0])
            for (a, b) in zip(points.dropFirst(), points.dropFirst(2)) {
                context.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a)
            }
            context.addLine(to: last)
            context.strokePath()
        case .arrow:
            let length = hypot(last.x - points[0].x, last.y - points[0].y)
            guard length > 0 else { return }
            let (x, y) = ((last.x - points[0].x) / length, (last.y - points[0].y) / length)
            let head = min(length, width * 4.5), half = head * 0.45
            let neck = CGPoint(x: last.x - x * head, y: last.y - y * head)
            context.move(to: points[0])
            context.addLine(to: CGPoint(x: neck.x + x * head * 0.2, y: neck.y + y * head * 0.2))
            context.strokePath()
            context.move(to: last)
            context.addLine(to: CGPoint(x: neck.x - y * half, y: neck.y + x * half))
            context.addLine(to: CGPoint(x: neck.x + y * half, y: neck.y - x * half))
            context.closePath()
            context.fillPath()
        case .box: context.stroke(frame)
        case .oval: context.strokeEllipse(in: frame)
        case .redact, .crop: break
        }
    }
}

package struct Markup: Sendable {
    package let image: CGImage
    package private(set) var marks: [Mark] = []
    private var undone: [Mark] = []
    private var kept: [Mark] = []

    package init(_ image: CGImage) { self.image = image }

    package var size: CGSize { CGSize(width: image.width, height: image.height) }
    /// The part that is shown and saved, in whole pixels of the full picture. Marks keep their places in that picture.
    package var frame: CGRect {
        let whole = CGRect(origin: .zero, size: size)
        return marks.last { $0.tool == .crop }.map { $0.frame.integral.intersection(whole) } ?? whole
    }
    package var canUndo: Bool { !marks.isEmpty }
    package var canRedo: Bool { !undone.isEmpty }
    /// There is something to save that the last saved copy does not show.
    package var dirty: Bool { !marks.isEmpty && marks != kept }
    package var redacts: Bool { marks.contains { $0.tool == .redact } }
    /// The thin line. It stays readable when a large capture is fitted to a small place.
    package var stroke: CGFloat { min(max(max(frame.width, frame.height) / 400, 2), 12) }

    package mutating func add(_ mark: Mark) {
        guard mark.visible else { return }
        marks.append(mark)
        undone = []
    }
    package mutating func undo() { if let mark = marks.popLast() { undone.append(mark) } }
    package mutating func redo() { if let mark = undone.popLast() { marks.append(mark) } }
    package mutating func keep(_ saved: [Mark]) { kept = saved }

    /// One flat picture. Redacted pixels are replaced and cropped ones left out, and no layer holds the old ones.
    package func flattened() throws -> CGImage {
        let frame = frame
        let own = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
        guard let space = own ?? CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(frame.width), height: Int(frame.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw CaptureIssue.encoder }
        context.draw(image, in: CGRect(origin: CGPoint(x: -frame.minX, y: frame.maxY - size.height), size: size))
        context.translateBy(x: -frame.minX, y: frame.maxY)
        context.scaleBy(x: 1, y: -1)
        for mark in marks { mark.draw(in: context) }
        guard let result = context.makeImage() else { throw CaptureIssue.encoder }
        return result
    }
}
