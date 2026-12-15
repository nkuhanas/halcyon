// A point-based, top-left canvas for both the layer-backed view and in-memory frames.
// Nothing in this file starts AppKit, opens a window, or inspects a screen.
import CoreGraphics
import CoreText
import Foundation
import Dispatch

struct Ink: Hashable {
    private let rgb: Int
    let color: CGColor

    init(_ rgb: Int, _ alpha: CGFloat = 1) {
        self.rgb = rgb
        color = CGColor(
            srgbRed: CGFloat((rgb >> 16) & 255) / 255,
            green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255,
            alpha: alpha)
    }

    func opacity(_ alpha: CGFloat) -> Ink { Ink(rgb, alpha) }

    static let base = Ink(0x101119)
    static let panel = Ink(0x191b26)
    static let raised = Ink(0x232634)
    static let edge = Ink(0x333646)
    static let shadow = Ink(0x02030A)
    static let white = Ink(0xffffff)
    static let text = Ink(0xf3f5ff)
    static let note = Ink(0xbac1d7)
    static let dim = Ink(0x969fbb)
    static let blue = Ink(0x94baff)
    static let blueAction = Ink(0x456bec)
    static let violet = Ink(0xb3a2ff)
    static let mint = Ink(0x6bdfc6)
    static let amber = Ink(0xffbc76)
    static let coral = Ink(0xff8f97)
}

extension CGRect {
    init(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
        self.init(x: x, y: y, width: max(0, width), height: max(0, height))
    }

    func inset(_ dx: CGFloat, _ dy: CGFloat) -> CGRect {
        CGRect(minX + dx, minY + dy, width - 2 * dx, height - 2 * dy)
    }

    func left(_ length: CGFloat) -> CGRect { CGRect(minX, minY, min(length, width), height) }
    func right(_ length: CGFloat) -> CGRect {
        let size = min(length, width)
        return CGRect(maxX - size, minY, size, height)
    }
    func dropping(_ leading: CGFloat = 0, trailing: CGFloat = 0) -> CGRect {
        CGRect(minX + leading, minY, width - leading - trailing, height)
    }

    func center(_ size: CGFloat) -> CGRect {
        CGRect(midX - size / 2, midY - size / 2, size, size)
    }

    func path(_ radius: CGFloat) -> CGPath {
        let r = max(0, min(radius, min(width, height) / 2))
        return CGPath(roundedRect: self, cornerWidth: r, cornerHeight: r, transform: nil)
    }
}

package enum Face: Hashable {
    case body, medium, bold, mono

    func font(_ size: CGFloat) -> CTFont {
        if self == .mono { return CTFontCreateWithName("Menlo" as CFString, size, nil) }
        let role: CTFontUIFontType = self == .bold ? .emphasizedSystem : .system
        let base = CTFontCreateUIFontForLanguage(role, size, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        if self != .medium { return base }
        let attrs = [kCTFontTraitsAttribute: [kCTFontWeightTrait: 0.23]] as CFDictionary
        return CTFontCreateCopyWithAttributes(base, size, nil, CTFontDescriptorCreateWithAttributes(attrs))
    }
}

// The same snippets recur across both displays, ticks and the palette. Keep a hard
// limit so that a changing clock, widget value or status cannot grow storage forever.
package final class TypeCache {
    struct Run {
        let line: CTLine
        let width, baseline: CGFloat
    }
    private struct Style: Hashable {
        let face: Face
        let size: CGFloat
    }
    private struct Key: Hashable {
        let text: String
        let style: Style
    }
    private var fonts: [Style: CTFont] = [:]
    private var lines: [Key: Run] = [:]
    package static let capacity = 1024
    package var count: Int { lines.count }

    // Explicit offscreen diagnostics only. Ordinary draws take no per-label
    // timestamps. Shape time covers cache misses, draw time is CTLineDraw.
    package struct Profile {
        package var textNs: UInt64 = 0
        package var shapeNs: UInt64 = 0
        package var textDraws = 0
        package var shapedLines = 0
    }
    package fileprivate(set) var profile: Profile?
    package func startProfile() { profile = Profile() }

    func invalidate() { lines.removeAll(keepingCapacity: true) }

    func run(_ string: String, _ size: CGFloat, _ face: Face) -> Run {
        let style = Style(face: face, size: size)
        let key = Key(text: string, style: style)
        if let known = lines[key] { return known }
        let started = profile == nil ? 0 : DispatchTime.now().uptimeNanoseconds
        let font = fonts[style] ?? face.font(size)
        fonts[style] = font
        let attributes = [
            NSAttributedString.Key(kCTFontAttributeName as String): font as Any,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true as Any,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
        let value = Run(
            line: line, width: CTLineGetTypographicBounds(line, nil, nil, nil),
            baseline: (CTFontGetAscent(font) - CTFontGetDescent(font)) / 2)
        if lines.count >= Self.capacity { lines.removeAll(keepingCapacity: true) }
        lines[key] = value
        if profile != nil {
            profile?.shapeNs += DispatchTime.now().uptimeNanoseconds - started
            profile?.shapedLines += 1
        }
        return value
    }
}

enum Align { case left, center, right }

package struct Canvas {
    let context: CGContext
    let type: TypeCache
    var needsDraw: ((CGRect) -> Bool)?

    package init(context: CGContext, type: TypeCache, needsDraw: ((CGRect) -> Bool)? = nil) {
        self.context = context
        self.type = type
        self.needsDraw = needsDraw
    }

    // Query in view coordinates, before applying any glyph transform. Hit
    // regions are emitted even when painting their contents can be skipped.
    func paints(_ rect: CGRect) -> Bool { needsDraw?(rect.insetBy(dx: -3, dy: -3)) ?? true }

    func fill(_ rect: CGRect, _ ink: Ink, _ radius: CGFloat = 0) {
        guard !rect.isEmpty, paints(rect) else { return }
        context.setFillColor(ink.color)
        if radius == 0 {
            context.fill(rect)
        } else {
            context.addPath(rect.path(radius))
            context.fillPath()
        }
    }

    func outline(_ rect: CGRect, _ ink: Ink, _ radius: CGFloat = 0, _ width: CGFloat = 1) {
        guard rect.width > width, rect.height > width, paints(rect) else { return }
        context.setLineWidth(width)
        context.setStrokeColor(ink.color)
        context.addPath(rect.inset(width / 2, width / 2).path(max(0, radius - width / 2)))
        context.strokePath()
    }

    func dot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ ink: Ink) {
        let rect = CGRect(x - radius, y - radius, radius * 2, radius * 2)
        guard paints(rect) else { return }
        context.setFillColor(ink.color)
        context.fillEllipse(in: rect)
    }

    func line(_ points: [CGPoint], _ ink: Ink, _ thickness: CGFloat = 1.5) {
        context.setStrokeColor(ink.color)
        context.setLineWidth(thickness)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.addLines(between: points)
        context.strokePath()
    }

    func polygon(_ points: [CGPoint], _ ink: Ink) {
        context.setFillColor(ink.color)
        context.addLines(between: points)
        context.closePath()
        context.fillPath()
    }

    func clip(_ rect: CGRect, body: () -> Void) {
        guard !rect.isEmpty else { return }
        context.saveGState()
        context.clip(to: rect)
        body()
        context.restoreGState()
    }

    func gradient(_ rect: CGRect, _ start: Ink, _ end: Ink) {
        guard !rect.isEmpty, paints(rect),
            let grad = CGGradient(
                colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                colors: [start.color, end.color] as CFArray, locations: nil)
        else { return }
        clip(rect) {
            context.drawLinearGradient(
                grad, start: CGPoint(x: rect.minX, y: rect.minY),
                end: CGPoint(x: rect.maxX, y: rect.maxY), options: [])
        }
    }

    package func width(_ value: String, _ size: CGFloat, _ face: Face = .body) -> CGFloat {
        ceil(type.run(value, size, face).width)
    }

    func text(
        _ value: String, _ rect: CGRect, _ size: CGFloat = 13, _ color: Ink = .text, _ face: Face = .body,
        _ align: Align = .left
    ) {
        guard rect.width > 3, rect.height >= size, !value.isEmpty, paints(rect) else { return }
        let run = type.run(value, size, face)
        var (line, length) = (run.line, run.width)
        if length > rect.width {
            let suffix = type.run("…", size, face)
            guard suffix.width < rect.width,
                let clipped = CTLineCreateTruncatedLine(line, rect.width, .end, suffix.line)
            else { return }
            line = clipped
            length = CTLineGetTypographicBounds(clipped, nil, nil, nil)
        }
        let offset: CGFloat = switch align {
        case .left: 0
        case .center: (rect.width - length) / 2
        case .right: rect.width - length
        }
        context.saveGState()
        context.setFillColor(color.color)
        context.translateBy(x: rect.minX + offset, y: (rect.midY + run.baseline).rounded())
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        context.textPosition = .zero
        if type.profile == nil {
            CTLineDraw(line, context)
        } else {
            let start = DispatchTime.now().uptimeNanoseconds
            CTLineDraw(line, context)
            type.profile?.textNs += DispatchTime.now().uptimeNanoseconds - start
            type.profile?.textDraws += 1
        }
        context.restoreGState()
    }

    package func wrapped(_ text: String, maxWidth: CGFloat, size: CGFloat) -> [String] {
        var lines = [String]()
        var current = ""
        for token in text.split(whereSeparator: \.isWhitespace) {
            let joined = current.isEmpty ? String(token) : current + " " + token
            if width(joined, size) <= maxWidth {
                current = joined
                continue
            }
            if !current.isEmpty { lines.append(current) }
            current = String(token)
            // Operation keys and resource IDs need not contain any spaces.
            if width(current, size) > maxWidth {
                current = ""
                for glyph in token {
                    if !current.isEmpty, width(current + String(glyph), size) > maxWidth {
                        lines.append(current)
                        current = ""
                    }
                    current.append(glyph)
                }
            }
        }
        if !current.isEmpty { lines.append(current) }
        return lines
    }

    func paragraph(_ value: String, _ rect: CGRect, _ size: CGFloat = 13, _ ink: Ink = .note) {
        let advance = ceil(size * 1.45)
        let lines = wrapped(value, maxWidth: rect.width, size: size)
        let count = Int(rect.height / advance)
        for i in 0..<min(count, lines.count) {
            let string = i == count - 1 ? lines[i...].joined(separator: " ") : lines[i]
            text(string, CGRect(rect.minX, rect.minY + CGFloat(i) * advance, rect.width, advance), size, ink)
        }
    }
}
