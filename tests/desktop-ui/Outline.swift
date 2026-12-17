import AppKit
import HalcyonAppearance
import HalcyonUI

extension Checks {
    static func outline(_ save: URL?) throws {
        for bad in [CGRect.zero, CGRect(x: 50, y: 1, width: -800, height: 500),
                    CGRect(x: 40, y: 0, width: 32, height: 900),
                    CGRect(x: 0, y: 0.5, width: 800, height: 500),
                    CGRect(x: 0, y: 0, width: 60_000, height: 500)] {
            try expect(FocusOutline(frame: bad) == nil, "unsafe strip dimensions")
        }
        for box in [CGRect(x: -2560, y: 120, width: 2560, height: 1440),
                    CGRect(x: 0, y: -852, width: 1512, height: 948),
                    CGRect(x: 0, y: 0, width: 48, height: 48)] {
            guard let strips = FocusOutline(frame: box)?.strips, strips.count == 4 else { throw Failure("strips") }
            for (index, strip) in strips.enumerated() {
                let frame = strip.frame
                try expect(box.contains(frame) && frame.width * frame.height < box.width * box.height / 3,
                           "bounded storage")
                try expect(strips.prefix(index).allSatisfy { !frame.intersects($0.frame) }, "strip overlap")
                try expect(strip.pathBounds.offsetBy(dx: frame.minX, dy: frame.minY) == box, "path coordinates")
                let view = OutlineStrip(strip, theme: .storm)
                let panel = SurfacePanel(view, role: .decoration)
                panel.setFrame(frame, display: false)
                try expect(view.hitTest(.zero) == nil && panel.frame == frame && !panel.isVisible &&
                           panel.level == .normal && !panel.isFloatingPanel && !panel.hasShadow &&
                           !panel.collectionBehavior.contains(.canJoinAllSpaces), "noninteractive panel geometry")
                panel.close()
            }
        }
        let frame = CGRect(x: 14, y: 14, width: 326, height: 188)
        guard let outline = FocusOutline(frame: frame) else { throw Failure("example") }
        let sample = SplitExample(frame: CGRect(x: 0, y: 0, width: 576, height: 216))
        var parts = [OutlineStrip]()
        for strip in outline.strips {
            let layer = OutlineStrip(strip, theme: .storm)
            layer.frame = strip.frame
            parts.append(layer)
            sample.addSubview(layer)
        }
        // A transparent canvas exercises seam continuity, center and corners
        // through the same four actual NSViews the live host uses.
        guard let pixels = NSBitmapImageRep(data: try image(sample)) else { throw Failure("outline bitmap") }
        let scale = pixels.pixelsWide / Int(sample.bounds.width)
        let top = Int(frame.minY) * scale
        let right = Int(frame.maxX) * scale
        func alpha(_ x: Int, _ y: Int) -> CGFloat { pixels.colorAt(x: x, y: y)?.alphaComponent ?? -1 }
        for offset in 0..<(2 * scale) {
            for i in (top + 12 * scale)..<Int(frame.maxY - 12) * scale {
                try expect(alpha(top + offset, i) > 0.89 && alpha(right - offset - 1, i) > 0.89, "side seam")
                try expect(alpha(i, top + offset) > 0.89 && alpha(i, Int(frame.maxY) * scale - offset - 1) > 0.89,
                           "horizontal edge")
            }
        }
        try expect(alpha(top, top) == 0 && alpha(top + 2 * scale, 92 * scale) == 0 &&
                   alpha(110 * scale, 85 * scale) == 0 && alpha(right, 95 * scale) == 0,
                   "transparent corners, center and neighbor")
        func render(_ theme: DesktopTheme) throws -> Data {
            sample.theme = theme
            for (view, plan) in zip(parts, outline.strips) { view.apply(plan, theme: theme) }
            return try image(sample)
        }
        let storm = try render(.storm)
        let mocha = try render(.mocha)
        let ivory = try render(.ivory)
        try expect(storm != mocha && ivory != storm && ivory != mocha && (try render(.storm)) == storm, "focus palette round trip")
        if let save {
            try storm.write(to: save.appendingPathComponent("focus-storm.png"), options: .withoutOverwriting)
            try ivory.write(to: save.appendingPathComponent("focus-ivory.png"), options: .withoutOverwriting)
            try mocha.write(to: save.appendingPathComponent("focus-mocha.png"), options: .withoutOverwriting)
        }
        print("PASS · four detached focus strips, transparent center, gradient, corners, seams and profile themes")
    }
}

@MainActor
private final class SplitExample: NSView {
    var theme: DesktopTheme? { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = theme?.colors else { return }
        Paint.fill(bounds, NSColor.ink(c.crust), radius: 0)
        for (x, width, name) in [(14, 326, "Editor"), (340, 222, "Terminal")] {
            let tile = CGRect(x: x, y: 14, width: width, height: 188)
            Paint.fill(tile, NSColor.ink(c.base), radius: 12)
            for (index, tone) in [c.red, c.yellow, c.green].enumerated() {
                Paint.fill(CGRect(x: x + 15 + 16 * index, y: 179, width: 10, height: 10),
                           NSColor.ink(tone), radius: 5)
            }
            Paint.text(name, CGRect(x: x, y: 172, width: width, height: 24), 12, NSColor.ink(c.subtle),
                       weight: .medium, align: .center)
            Paint.fill(CGRect(x: x + 8, y: 166, width: width - 16, height: 1), NSColor.ink(c.track), radius: 0)
        }
        let lines = ["let selection = desk.selection", "if let window = selection {", "    drawOutline(for: window)", "}"]
        for (i, line) in lines.enumerated() {
            Paint.text(String(i + 1), CGRect(x: 30, y: 130 - i * 23, width: 18, height: 19),
                       12, NSColor.ink(c.dim), digits: true)
            Paint.text(line, CGRect(x: 54, y: 130 - i * 23, width: 260, height: 19),
                       13, NSColor.ink(i == 2 ? c.green : c.text), digits: true)
        }
        Paint.fill(CGRect(x: 65, y: 62, width: 2, height: 17), NSColor.ink(c.blue), radius: 0)
        Paint.text("❯  swift build", CGRect(x: 358, y: 130, width: 170, height: 19), 13, NSColor.ink(c.text), digits: true)
        Paint.text("Build complete!", CGRect(x: 358, y: 107, width: 170, height: 19), 13, NSColor.ink(c.subtle), digits: true)
    }
}
