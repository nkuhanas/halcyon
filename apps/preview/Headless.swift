import DesktopPresentation
import CoreGraphics
import Foundation
import ImageIO
import OfflineDesktop

struct PreviewError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

// A software bitmap of the same point-space drawing commands. This path never
// obtains content or geometry from the host desktop.
struct Bitmap {
    let context: CGContext
    let size: CGSize

    init(width: Int = 1296, height: Int = 784, scale: Int = 1) throws {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let surface = CGContext(data: nil, width: width * scale, height: height * scale,
                                    bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                    bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        else { throw PreviewError("Could not create a software canvas") }
        self.size = CGSize(width: width, height: height)
        self.context = surface
        surface.translateBy(x: 0, y: CGFloat(height * scale))
        surface.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
    }

    func draw(_ view: Preview, railsOnly: Bool = false, damage: [CGRect]? = nil) {
        context.saveGState()
        if let damage {
            context.clip(to: damage)
            view.draw(context, size: size) { frame in damage.contains(where: { frame.intersects($0) }) }
        } else {
            view.draw(context, size: size, railsOnly: railsOnly)
        }
        context.restoreGState()
        context.flush()
    }

    func write(_ url: URL) throws {
        guard let image = context.makeImage(),
            let writer = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)
        else { throw PreviewError("Cannot create \(url.lastPathComponent)") }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer) else { throw PreviewError("PNG export failed") }
    }
}

enum Headless {
    static func render(to path: String) throws {
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bitmap = try Bitmap()
        let view = Preview()
        func write(_ name: String) throws {
            bitmap.draw(view)
            try bitmap.write(directory.appendingPathComponent(name + ".png"))
            print("Rendered \(name) at t\(view.scene.tick)")
        }
        try write("workspace")
        view.send(.scenario(.revocation))
        for tick in 1...26 {
            view.send(.next)
            if tick == 23 {
                try write("agent")
                guard let tree = view.targets.first(where: { $0.action == .open(.tree(2)) }) else {
                    throw PreviewError("Agent tree inspector unavailable")
                }
                let center = CGPoint(x: tree.frame.midX, y: tree.frame.midY)
                view.mouseDown(center)
                view.mouseUp(center)
                view.hover(nil)
                try write("tree")
                view.key(.escape)
            }
        }
        try write("revoked")
        view.key(.commands)
        try write("palette")
        view.key(.escape)
        let laptop = try Bitmap(width: 1040, height: 660)
        laptop.draw(view)
        try laptop.write(directory.appendingPathComponent("compact.png"))
        print("Rendered compact at t\(view.scene.tick)")
        for tick in 27...60 {
            view.send(.next)
            if tick == 40 { try write("detached") }
            if tick == 54 { try write("reconnected") }
        }
        bitmap.draw(view)
        guard let group = view.targets.first(where: { $0.action == .open(.telemetry) }) else {
            throw PreviewError("Telemetry unavailable after reconnection")
        }
        let point = CGPoint(x: group.frame.midX, y: group.frame.midY)
        view.mouseDown(point)
        view.mouseUp(point)
        view.hover(nil)
        try write("providers")
        view.key(.escape)
        view.send(.scenario(.recovery))
        for _ in 1...45 { view.send(.next) }
        bitmap.draw(view)
        view.mouseDown(point)
        view.mouseUp(point)
        view.hover(nil)
        guard view.panel == .telemetry else { throw PreviewError("Missing changed provider set") }
        try write("conditions")
        view.key(.escape)
        view.send(.scenario(.sandbox))
        for action: DesktopAction in [.allocate, .fault, .secondary] { view.send(.run(action)) }
        try write("fenced")
        for (scenario, time, name) in [(Scenario.workflow, 7, "workflow"), (.workflow, 26, "terminal"),
                                       (.recovery, 7, "partial"), (.recovery, 30, "gap"),
                                       (.success, 24, "verified"), (.success, 120, "success")] {
            view.send(.scenario(scenario))
            for _ in 0..<min(time, view.scene.length) { view.send(.next) }
            try write(name)
        }
    }
}
