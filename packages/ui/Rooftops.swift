import AppKit
import HalcyonAppearance

/// SwiftPM embeds the three local drawings in the executable. AppKit can
/// resolve a single SVG use, but skips references inside another symbol.
/// Keep the crowns in their branches and never load a URL from a profile.
@MainActor
package enum RooftopsArt {
    package enum Part: CaseIterable { case rail, title, links }
    private static var cache: [DesktopTheme: [Part: NSImage]] = [:]

    // Fixed upper bound of three images per theme. The rail only needs its
    // own miniature. No parsing or vector traversal on meter updates.
    package static func image(_ part: Part, theme: DesktopTheme) -> NSImage? {
        if let cached = cache[theme]?[part] { return cached }
        let bytes = switch part {
        case .rail: PackageResources.Rail_svg
        case .title: PackageResources.Title_svg
        case .links: PackageResources.Links_svg
        }
        var svg = String(decoding: bytes, as: UTF8.self)
        for (source, match) in paints(theme) {
            svg = svg.replacingOccurrences(of: source, with: match)
        }
        guard let vector = NSImage(data: Data(svg.utf8)), vector.isValid else { return nil }
        // The engraving tops out at 208 points. Rasterize at its exact
        // Retina size so full-size panels never resample on each draw.
        let size = part == .links ? CGSize(width: 208, height: 208) : vector.size
        let scale: CGFloat = 2
        let w = Int(ceil(size.width * scale)), h = Int(ceil(size.height * scale))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        vector.draw(in: CGRect(x: 0, y: 0, width: w, height: h), from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        // Apply opacity to the finished print, preserving overlaps within
        // the drawing without a separate transparency group every frame.
        if part == .links {
            context.setBlendMode(.destinationIn)
            context.setFillColor(gray: 0, alpha: theme == .ivory ? 0.196 : 0.176)
            context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        }
        guard let pixels = context.makeImage() else { return nil }
        let result = NSImage(cgImage: pixels, size: size)
        cache[theme, default: [:]][part] = result
        return result
    }

    /// Map the original drawing inks once. These are decorative colors
    /// only. Labels, selection, status and interaction stay semantic.
    private static func paints(_ theme: DesktopTheme) -> [(String, String)] {
        switch theme {
        case .storm: []
        case .ivory:
            [("#A4AFBD", "#ABA999"), ("#6F7889", "#767468"), ("#FAEBBD", "#FBE7AE"),
             ("#41495C", "#48473F"), ("#ECD494", "#DAB566"), ("#EDD087", "#D8AF59"),
             ("#F3DC9F", "#E8C87F"), ("#DAB979", "#AC8444"), ("#E8D098", "#D0B174"),
             ("#252B37", "#E1DDC9"), ("#E4F0FB", "#414139"), ("#E7CA91", "#765C34")]
        case .mocha:
            [("#A4AFBD", "#AFABC8"), ("#6F7889", "#74758D"), ("#41495C", "#39394F"),
             ("#252B37", "#1E1E2E"), ("#E4F0FB", "#CDD6F4"), ("#E7CA91", "#EBCBA0")]
        }
    }

    // Use a repeating four-point tile, never thousands of separate paths.
    private static var stocks: [DesktopTheme: CGImage] = [:]
    static func stock(_ theme: DesktopTheme) -> CGImage? {
        if let result = stocks[theme] { return result }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let ink = NSColor.ink(theme.colors.text)
        context.setFillColor(ink.withAlphaComponent(0.06).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 0.7))
        context.fill(CGRect(x: 0, y: 0, width: 0.7, height: 8))
        context.setFillColor(ink.withAlphaComponent(theme == .ivory ? 0.18 : 0.145).cgColor)
        context.fillEllipse(in: CGRect(x: 2.7, y: 2.7, width: 2.6, height: 2.6))
        let result = context.makeImage()
        stocks[theme] = result
        return result
    }
}

extension PanelPalette {
    package var line: NSColor { .ink(theme.rooftops.line) }
    package var selected: NSColor { .ink(theme.rooftops.selection) }
    package var selectedText: NSColor { .ink(theme.rooftops.selectedText) }
    package var titleText: NSColor { .ink(theme.rooftops.headerText) }
    package var warning: NSColor { .ink(theme.rooftops.caution) }
    package var appearance: NSAppearance? { NSAppearance(named: theme == .ivory ? .aqua : .darkAqua) }

    /// Draw into a flipped view. All artwork is anchored to the original
    /// bounds so a partially invalidated row aligns with its neighbours.
    package func drawPanel(_ area: CGRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: area.minX, y: area.minY)
        let bounds = CGRect(origin: .zero, size: area.size)
        context.clip(to: bounds)
        surface.setFill()
        bounds.fill()
        if let dots = RooftopsArt.stock(theme) {
            context.draw(dots, in: CGRect(origin: bounds.origin, size: CGSize(width: 4, height: 4)), byTiling: true)
        }
        let w = bounds.width, h = bounds.height
        if h >= 65 {
            context.setStrokeColor(text.withAlphaComponent(theme == .ivory ? 0.164 : 0.122).cgColor)
            context.setLineWidth(0.65)
            for gap: CGFloat in [0, 6] {
                let a = w * 0.82 - gap, b = w * 0.055 + gap, d = min(w * 0.56, h * 0.74)
                context.move(to: CGPoint(x: a, y: 0))
                context.addLine(to: CGPoint(x: a - h, y: h))
                context.move(to: CGPoint(x: b, y: 0))
                context.addLine(to: CGPoint(x: b + h, y: h))
                context.move(to: CGPoint(x: d + gap, y: 0))
                context.addQuadCurve(to: CGPoint(x: 0, y: d + gap),
                                     control: CGPoint(x: d * 0.72 + gap, y: d * 0.69 + gap))
            }
            context.strokePath()
            let width = min(208, w * 0.52, h * 0.74)
            let corner = CGRect(x: bounds.maxX - width, y: bounds.maxY - width, width: width, height: width)
            if context.boundingBoxOfClipPath.intersects(corner) {
                RooftopsArt.image(.links, theme: theme)?.draw(in: corner, from: .zero, operation: .sourceOver,
                    fraction: 1, respectFlipped: true, hints: nil)
            }
        }
        line.withAlphaComponent(0.72).setStroke()
        NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()
        text.setFill()
        CGRect(x: bounds.maxX - 6, y: bounds.maxY - 6, width: 3, height: 3).fill()
    }

    package func band(_ bounds: CGRect, title: String, icon: String, reserve: CGFloat = 48,
                      height: CGFloat = 36, stripe: NSColor? = nil) {
        let frame = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: height)
        guard let context = NSGraphicsContext.current?.cgContext, context.boundingBoxOfClipPath.intersects(frame)
        else { return }
        NSColor.ink(theme.rooftops.header).setFill()
        frame.fill()
        RooftopsArt.image(.title, theme: theme)?.draw(in: frame, from: .zero, operation: .sourceOver,
                                                       fraction: 1, respectFlipped: true, hints: nil)
        if let stripe {
            stripe.setFill()
            CGRect(x: frame.minX, y: frame.minY, width: 4, height: height).fill()
        }
        Paint.icon(icon, CGRect(x: frame.minX + 12, y: frame.midY - 8, width: 16, height: 16), titleText)
        let label = CGRect(x: frame.minX + 36, y: frame.minY, width: frame.width - 36 - reserve, height: height)
        if (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 15, weight: .semibold)]).width > frame.width * 0.25 {
            NSColor.ink(theme.rooftops.header).withAlphaComponent(0.75).setFill()
            label.insetBy(dx: -3, dy: 1).fill()
        }
        Paint.text(title, label, 15, titleText, weight: .semibold)
    }
}
