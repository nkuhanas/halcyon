import AppKit
import CaptureMedia
import CaptureUI
import HalcyonAppearance

@MainActor
enum Render {
    static func screen(_ theme: DesktopTheme, zoom: Int = 1) throws -> CGImage {
        let width = 1160, height = 837
        guard let ctx = CGContext(data: nil, width: width * zoom, height: height * zoom, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw CaptureIssue.encoder }
        ctx.translateBy(x: 0, y: CGFloat(ctx.height))
        ctx.scaleBy(x: CGFloat(zoom), y: -CGFloat(zoom))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        let thumb = try Charts.image()
        let items: [Card] = [
            .recording(kind: .video, elapsed: 61, detail: "2560 × 1406  ·  Mac audio on", expanded: false),
            .recording(kind: .gif, elapsed: 12, detail: "800 × 450  ·  15 fps  ·  60s limit", expanded: true),
            .saved(title: "Screenshot saved and copied", detail: "1512 × 982  ·  Drag to attach", preview: thumb, format: "png"),
            .saved(title: "MP4 saved", detail: "2560 × 1406  ·  78.2s  ·  Drag to attach", preview: thumb, format: "mp4"),
            .launch, .permission(requested: false),
        ]
        for (i, card) in items.enumerated() {
            let x = i % 2 * 580, y = [0, 128, 321][i / 2]
            ctx.saveGState()
            ctx.translateBy(x: CGFloat(x), y: CGFloat(y))
            NSColor(srgbRed: 0.20, green: 0.32, blue: 0.38, alpha: 1).setFill()
            CGRect(x: 0, y: 0, width: 580, height: 544 - y).fill()
            NSColor(srgbRed: 0.14, green: 0.16, blue: 0.21, alpha: 1).setFill()
            CGRect(x: 0, y: 0, width: 580, height: 34).fill()
            let attached = i % 2 == 0
            if attached {
                NSColor.black.setFill()
                CGRect(x: 185, y: 0, width: 210, height: 34).fill()
            }
            ctx.translateBy(x: (580 - card.size.width) / 2, y: attached ? 34 : 42)
            card.draw(theme: theme, attached: attached)
            ctx.restoreGState()
        }
        ctx.translateBy(x: 0, y: 544)
        ctx.draw(thumb, in: CGRect(x: 0, y: 0, width: 1000, height: 293))
        let screen = Surface(id: 1, frame: CGRect(x: 0, y: 0, width: 1000, height: 293), scale: 2)
        var selection = Selection(.video, screen: screen)
        selection.begin(CGPoint(x: 249, y: 101))
        selection.end(CGPoint(x: 751, y: 233))
        selection.draw(theme: theme, window: nil, picking: false, instructions: true)
        guard let image = ctx.makeImage() else { throw CaptureIssue.encoder }
        return image
    }

    static func check(_ directory: URL?) throws {
        let storm = try ImageCodec.png(screen(.storm)), mocha = try ImageCodec.png(screen(.mocha))
        let ivory = try ImageCodec.png(screen(.ivory))
        let again = try ImageCodec.png(screen(.storm))
        try expect(again == storm && storm != mocha && ivory != storm && ivory != mocha, "palette round trip")
        if let directory {
            try storm.write(to: directory.appendingPathComponent("storm.png"))
            try ivory.write(to: directory.appendingPathComponent("ivory.png"))
            try mocha.write(to: directory.appendingPathComponent("mocha.png"))
        }
    }
}
