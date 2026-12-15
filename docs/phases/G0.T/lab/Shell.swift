// Offscreen only. Never order, key, activate, capture or inject events.
import AppKit
import SwiftUI

private let width = 1440
private let height = 34
private let barSize = CGSize(width: width, height: height)
private let bounds = CGRect(origin: .zero, size: barSize)

@MainActor private final class Entry: ObservableObject {
    @Published var text: String
    init(_ text: String) { self.text = text }
}
private struct LiveText: View {
    @ObservedObject var entry: Entry
    var body: some View { Text(entry.text).font(.system(size: 13, design: .monospaced)) }
}
private struct Retained: View {
    let labels: [Entry]
    var body: some View {
        HStack(spacing: 0) {
            ForEach(labels.indices, id: \.self) { k in
                LiveText(entry: labels[k])
                    .frame(width: barSize.width / CGFloat(labels.count), height: barSize.height)
                    .foregroundStyle(.white).background(k % 2 == 0 ? Color.blue : .black)
            }
        }
    }
}

private struct Strip: View {
    let labels: [String]
    var body: some View {
        HStack(spacing: 0) {
            ForEach(labels.indices, id: \.self) { k in
                Text(labels[k]).font(.system(size: 13, design: .monospaced))
                    .frame(width: barSize.width / CGFloat(labels.count), height: barSize.height)
                    .foregroundStyle(.white).background(k % 2 == 0 ? Color.blue : .black)
            }
        }
    }
}

private final class Surface: NSView {
    var labels: [String] = []
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
        .foregroundColor: NSColor.white,
    ]
    var strideX: CGFloat { barSize.width / CGFloat(labels.count) }

    func cell(_ k: Int) -> CGRect {
        // A dirty repaint must overwrite both edges. Avoid blending a fractional pixel twice.
        let l = (CGFloat(k) * strideX * 2).rounded() / 2
        let r = (CGFloat(k + 1) * strideX * 2).rounded() / 2
        return CGRect(x: l, y: 0, width: r - l, height: barSize.height)
    }
    func pick(_ p: CGPoint) -> Int? {
        guard self.bounds.contains(p) else { return nil }
        return min(labels.count - 1, Int(p.x / strideX))
    }
    override func draw(_ dirtyRect: NSRect) {
        for k in labels.indices where dirtyRect.intersects(cell(k)) {
            let frame = cell(k)
            (k % 2 == 0 ? NSColor.blue : .black).setFill()
            frame.fill()
            let text = labels[k] as NSString
            let size = text.size(withAttributes: attributes)
            text.draw(
                at: CGPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2),
                withAttributes: attributes)
        }
    }
}

@MainActor private final class Rail {
    let target: CGContext
    let gc: NSGraphicsContext
    let surface: Surface
    let root = CALayer()
    var labels: [CATextLayer] = []
    var entries: [Entry] = []
    var retained: ImageRenderer<Retained>?
    var dirty = 0

    init(_ display: Int, _ s: Scale, _ renderer: String) {
        target = CGContext(
            data: nil, width: 2 * width, height: 2 * height, bitsPerComponent: 8, bytesPerRow: 8 * width,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        target.scaleBy(x: 2, y: 2)
        gc = NSGraphicsContext(cgContext: target, flipped: false)
        surface = Surface(frame: bounds)
        for i in stride(from: display, to: s.spaces, by: s.displays) { surface.labels.append("W\(i+1)") }
        for i in stride(from: display, to: s.widgets, by: s.displays) { surface.labels.append("T\(i+1)") }
        precondition(surface.pick(CGPoint(x: 1, y: 12)) == 0 && surface.pick(CGPoint(x: -1, y: 12)) == nil)
        if renderer == "retained" {
            entries = surface.labels.map(Entry.init)
            retained = ImageRenderer(content: Retained(labels: entries))
            retained!.scale = 2
        }
        if renderer.hasPrefix("ca") {
            root.frame = bounds
            for k in surface.labels.indices {
                let cell = CATextLayer()
                cell.frame = surface.cell(k)
                cell.backgroundColor = (k % 2 == 0 ? NSColor.blue : .black).cgColor
                cell.alignmentMode = .center
                cell.contentsScale = 2
                cell.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
                cell.fontSize = 13
                cell.foregroundColor = NSColor.white.cgColor
                cell.string = surface.labels[k]
                root.addSublayer(cell)
                labels.append(cell)
            }
        }
    }
    func change(_ value: UInt64, _ step: Int) {
        let i = step % surface.labels.count
        let point = CGPoint(x: surface.cell(i).midX, y: 16)
        dirty = surface.pick(point)!
        precondition(dirty == i)
        surface.labels[dirty] = "V\(value%1000)"
    }
    func paint(_ renderer: String, _ all: Bool = false) {
        switch renderer {
        case "retained":
            entries[dirty].text = surface.labels[dirty]
            retained!.render(rasterizationScale: 2) { _, draw in draw(target) }
        case "swiftUI":
            let renderer = ImageRenderer(content: Strip(labels: surface.labels))
            renderer.scale = 2
            renderer.render(rasterizationScale: 2) { size, draw in
                precondition(abs(size.width - barSize.width) < 1.0)
                draw(target)
            }
        case "caDelta", "caDraw":
            labels[dirty].string = surface.labels[dirty]
            if renderer == "caDraw" || all { root.render(in: target) }
        default:
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = gc
            surface.draw(all || renderer == "appKit" ? bounds : surface.cell(dirty).insetBy(dx: 0.001, dy: 0))
            NSGraphicsContext.restoreGraphicsState()
        }
    }
    func fingerprint() -> UInt64 {
        target.flush()
        let p = target.data!.assumingMemoryBound(to: UInt32.self)
        var v: UInt64 = 0
        for j in 0..<4 * width * height { v = mix(v, UInt64(p[j])) }
        return v
    }
    func verify() -> Bool {
        target.flush()
        let p = target.data!.assumingMemoryBound(to: UInt8.self)
        var light = 0
        var dark = 0
        for i in stride(from: 0, to: 4 * width * height * 4, by: 4) {
            if p[i + 3] > 200 {
                if p[i] > 180 && p[i + 1] > 180 && p[i + 2] > 180 { light += 1 }
                if p[i] < 80 { dark += 1 }
            }
        }
        return light > 10 && dark > 1000
    }
}

@MainActor private func fixture() -> (NSPanel, NSPopover) {
    let app = NSApplication.shared
    if app.activationPolicy() != .prohibited { _ = app.setActivationPolicy(.prohibited) }
    precondition(app.activationPolicy() == .prohibited && !app.isActive)
    app.finishLaunching()
    let hud = NSPanel(
        contentRect: CGRect(x: 0, y: 0, width: 240, height: 96),
        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    hud.ignoresMouseEvents = true
    hud.contentView = NSTextField(labelWithString: "Fixture")
    let pop = NSPopover()
    pop.contentViewController = NSViewController()
    pop.contentViewController!.view = NSButton(title: "Fixture", target: nil, action: nil)
    return (hud, pop)
}

@main @MainActor struct Shell {
    static func main() {
        let tier = Int(CommandLine.arguments[1])!
        let mode = CommandLine.arguments[2]
        let s = Scale.tiers[tier]
        let rotating = ["A", "B", "C"].contains(mode)
        let renderer = rotating || mode == "hidden" ? "appDelta" : mode
        let (hud, pop) = fixture()
        let rails = (0..<s.displays).map { Rail($0, s, renderer) }
        for rail in rails {
            rail.paint(renderer, true)
            guard rail.verify() else {
                print("empty initial render")
                exit(51)
            }
        }
        let initial = rails.map { $0.fingerprint() }
        let external = (mode == "B" || mode == "C") ? lab_v1_create(Int32(tier), mode == "C" ? 2 : 0) : nil
        defer { if let external { lab_v1_destroy(external) } }
        var engine = mode == "A" ? Engine(s, false) : nil
        var graph = mode == "C" ? Graph(s) : nil
        var output = Array(repeating: Change(), count: s.windows)
        var digest: UInt64 = 0
        let n =
            (mode == "swiftUI" || mode == "retained")
            ? 100 : (rotating ? 1200 : (mode == "hidden" ? 30 : 240))
        let warm = (mode == "swiftUI" || mode == "retained") ? 5 : 20
        output.withUnsafeMutableBufferPointer { out in
            for i in 0..<(warm + n) {
                if i == warm { bench_begin(rotating ? "pipeline" : mode, n) }
                let t = now_ns()
                autoreleasepool {
                    if mode == "hidden" {
                        // No work queued by this fixture during suspension. Allow normal AppKit housekeeping.
                        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
                        return
                    }
                    var v = UInt64(i)
                    if mode == "A" {
                        let r = engine!.apply(15, i, out)
                        v = fold(r.0, out, r.1)
                    } else if mode == "B" {
                        let r = lab_v1_step(external!, 15, UInt32(i), out.baseAddress, out.count)
                        precondition(r.written <= out.count)
                        v = fold(r.digest, out, Int(r.written))
                    } else if mode == "C" {
                        let j = graph!.reduce(i)
                        let admission = graph!.admit(i)
                        let r = lab_v1_step(external!, 12, UInt32(i), out.baseAddress, out.count)
                        precondition(r.written == 0)
                        v = fold(mix(r.digest, admission), out, graph!.publish(j, out))
                    }
                    if renderer.hasPrefix("ca") {
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                    }
                    if rotating {
                        let rail = rails[i % s.displays]
                        rail.change(v, i / s.displays)
                        rail.paint(renderer)
                    } else {
                        for rail in rails {
                            rail.change(v, i)
                            rail.paint(renderer)
                        }
                    }
                    if renderer.hasPrefix("ca") { CATransaction.commit() }
                    digest = mix(digest, v)
                }
                if i >= warm { bench_sample(now_ns() - t) }
            }
        }
        bench_end(digest, UInt64(n), 0, 0, 0)
        for rail in rails {
            if mode == "caDelta" { rail.paint(renderer, true) }
            guard rail.verify() else { exit(52) }
        }
        let final = rails.map { $0.fingerprint() }
        guard zip(initial, final).allSatisfy({ ($0 == $1) == (mode == "hidden") }) else {
            print("raster check failed")
            exit(53)
        }
        print("{\"raster\":\"\(final.reduce(0,mix))\"}")
        precondition(!pop.isShown && !hud.isVisible && !hud.isKeyWindow && !NSApp.isActive)
    }
}
