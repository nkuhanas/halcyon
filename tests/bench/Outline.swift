import AppKit
import QuartzCore
import HalcyonAppearance
import HalcyonUI
import OfflineMetrics

/// The ordering check is opt-in. Its foreign reference and blocker are
/// clear, nonactivating windows in our own disposable child. All six frames
/// must remain fully outside the display union. No user window IDs as input.
@main @MainActor
private enum Probe {
    enum Failure: Error {
        case option, invalid, bitmap, launch, order, clipping, attention, cleanup, pair, bounds, position
    }

    static func main() {
        do {
            let app = NSApplication.shared
            guard app.activationPolicy() == .accessory || app.setActivationPolicy(.accessory)
            else { throw Failure.launch }
            switch Array(CommandLine.arguments.dropFirst()) {
            case ["--draw"]: try draw()
            case ["--check-order"]: try verify()
            case ["--private-child"]: try pair()
            default: throw Failure.option
            }
        } catch {
            FileHandle.standardError.write(Data("Outline check failed · \(error as? Failure ?? .invalid)\n".utf8))
            exit(1)
        }
    }

    private static func draw() throws {
        var rows = [String: [[UInt64]]]()
        for (width, height) in [(750, 948), (1512, 948), (3840, 2160)] {
            let bounds = CGRect(x: 0, y: 0, width: width, height: height)
            guard let plan = FocusOutline(frame: bounds) else { throw Failure.invalid }
            let views = plan.strips.map { OutlineStrip($0, theme: .storm) }
            let buffers = try views.map { view -> NSBitmapImageRep in
                guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Failure.bitmap }
                return bitmap
            }
            let bytes = UInt64(buffers.reduce(0) { $0 + $1.bytesPerRow * $1.pixelsHigh })
            let scale = buffers[0].pixelsWide / width
            let key = "\(width)x\(height)@\(scale)"
            for i in 0..<110 {
                autoreleasepool {
                    let start = TaskSample.read()
                    for (view, strip) in zip(views, plan.strips) {
                        view.apply(strip, theme: i.isMultiple(of: 2) ? .mocha : .storm)
                    }
                    for (view, bitmap) in zip(views, buffers) {
                        view.cacheDisplay(in: view.bounds, to: bitmap)
                    }
                    let end = TaskSample.read()
                    if i >= 10 {
                        rows[key, default: []].append([end.uptimeNs - start.uptimeNs, end.cpuNs - start.cpuNs,
                                                      bytes, end.physicalBytes, end.residentBytes])
                    }
                }
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        print(String(decoding: try encoder.encode(rows), as: UTF8.self))
    }

    private static let frame = CGRect(x: -25_000, y: -25_000, width: 108, height: 70)
    private static func checkBounds() throws {
        let screens = NSScreen.screens
        guard !screens.isEmpty, screens.allSatisfy({ !$0.frame.intersects(frame) }) else { throw Failure.clipping }
    }

    private static func pair() throws {
        try checkBounds()
        let panels = [frame, frame.insetBy(dx: 4, dy: 3)].map { SurfacePanel(frame: $0, role: .decoration) }
        defer { for panel in panels { panel.close() } }
        for panel in panels { panel.order(.above, relativeTo: 0) }
        NSApp.updateWindows()
        CATransaction.flush()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.050))
        guard panels[0].frame == frame, panels.allSatisfy({ $0.isVisible && !$0.isKeyWindow })
        else { throw Failure.bounds }
        FileHandle.standardOutput.write(Data([1]))
        var fd = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        for _ in 0..<10 {
            guard poll(&fd, 1, 5_000) == 1, FileHandle.standardInput.readData(ofLength: 1) == Data([2]) else { return }
            // The application can reorder both its windows while handling
            // a click. Only raise our two disposable peers, with no focus.
            try checkBounds()
            for panel in panels { panel.order(.above, relativeTo: 0) }
            NSApp.updateWindows()
            CATransaction.flush()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.025))
            FileHandle.standardOutput.write(Data([1]))
        }
        _ = poll(&fd, 1, 5_000)
    }

    private struct Row {
        let id: UInt32
        let frame: CGRect
        let ours: Bool
        let layer: Int
    }

    private static func rows(_ peer: pid_t, through: UInt32? = nil) throws -> [Row] {
        let options: CGWindowListOption = through == nil ? [.optionOnScreenOnly, .excludeDesktopElements] :
            [.optionOnScreenAboveWindow, .optionIncludingWindow, .excludeDesktopElements]
        guard let first = NSScreen.screens.first,
              let list = CGWindowListCopyWindowInfo(options, through ?? kCGNullWindowID)
                as? [[String: Any]] else { throw Failure.launch }
        return list.compactMap { item in
            guard let pid = item[kCGWindowOwnerPID as String] as? pid_t, pid == peer || pid == getpid(),
                  let id = item[kCGWindowNumber as String] as? UInt32,
                  let layer = item[kCGWindowLayer as String] as? Int, (0...1).contains(layer),
                  let raw = item[kCGWindowBounds as String] as? NSDictionary,
                  let f = CGRect(dictionaryRepresentation: raw) else { return nil }
            return Row(id: id, frame: CGRect(x: f.minX, y: first.frame.maxY - f.maxY,
                                            width: f.width, height: f.height), ours: pid == getpid(), layer: layer)
        }
    }

    private static func verify() throws {
        try checkBounds()
        let start = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let child = Process(), ready = Pipe(), stop = Pipe()
        child.executableURL = Bundle.main.executableURL
        child.arguments = ["--private-child"]
        child.standardInput = stop
        child.standardOutput = ready
        try child.run()
        defer {
            try? stop.fileHandleForWriting.close()
            child.waitUntilExit()
        }
        let surfaces = OutlineSurfaces()
        defer { surfaces.close() }
        var fd = pollfd(fd: ready.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
        guard poll(&fd, 1, 3_000) == 1, ready.fileHandleForReading.readData(ofLength: 1) == Data([1]),
              let plan = FocusOutline(frame: frame) else { throw Failure.launch }
        let pair = try rows(child.processIdentifier)
        guard pair.count == 2, pair[1].frame == frame, pair.allSatisfy({ !$0.ours }) else { throw Failure.pair }
        func confirm(_ theme: DesktopTheme) throws {
            try checkBounds()
            guard child.isRunning else { throw Failure.launch }
            surfaces.show(plan, theme: theme, above: Int(pair[1].id), plane: .relative)
            NSApp.updateWindows()
            CATransaction.flush()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.020))
            let observed = try rows(child.processIdentifier, through: pair[1].id)
            let independent = try rows(child.processIdentifier)
            guard observed.count == 6, observed.map(\.id) == independent.map(\.id), observed.first?.id == pair[0].id, observed.last?.id == pair[1].id,
                  surfaces.numbers.count == 4, observed.allSatisfy({ $0.layer == 0 }) else { throw Failure.order }
            for (strip, number) in zip(plan.strips, surfaces.numbers) {
                guard observed.contains(where: { $0.ours && $0.id == number && $0.frame == strip.frame })
                else { throw Failure.position }
            }
            guard !NSApp.isActive, start == NSWorkspace.shared.frontmostApplication?.processIdentifier
            else { throw Failure.attention }
        }
        for i in 0..<10 {
            let theme: DesktopTheme = i.isMultiple(of: 2) ? .storm : .mocha
            try confirm(theme)
            // Model a click bringing the target in front of its outline.
            // Move only our four test strips. No mouse event, AX action,
            // foreign write, app activation or real desktop target.
            let ids = surfaces.numbers
            for number in ids {
                guard let panel = NSApp.window(withWindowNumber: Int(number)) as? SurfacePanel,
                      panel.role == .decoration else { throw Failure.invalid }
                panel.order(.below, relativeTo: Int(pair[1].id))
            }
            NSApp.updateWindows()
            CATransaction.flush()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.020))
            let lowered = try rows(child.processIdentifier)
            guard lowered.count == 6, lowered.prefix(2).map(\.id) == pair.map(\.id),
                  lowered.suffix(4).allSatisfy({ $0.ours }) else { throw Failure.order }
            try confirm(theme)

            // Move to the front, unobstructed window. A new normal-level
            // order in the foreign process must not cover the border, even
            // without another submission from the panel host.
            let front = pair[0]
            guard let clear = FocusOutline(frame: front.frame),
                  NSWindow.Level.normal.rawValue == OutlinePlane.relative.rawValue,
                  NSWindow.Level.floating.rawValue > OutlinePlane.exposed.rawValue else { throw Failure.invalid }
            surfaces.show(clear, theme: theme, above: Int(front.id), plane: .exposed)
            NSApp.updateWindows()
            CATransaction.flush()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.020))
            try stop.fileHandleForWriting.write(contentsOf: Data([2]))
            guard poll(&fd, 1, 3_000) == 1, ready.fileHandleForReading.readData(ofLength: 1) == Data([1])
            else { throw Failure.launch }
            let lifted = try rows(child.processIdentifier, through: front.id)
            let visible = try rows(child.processIdentifier)
            guard lifted.count == 5, visible.count == 6, lifted.last?.id == front.id,
                  visible.prefix(5).map(\.id) == lifted.map(\.id),
                  visible.suffix(2).map(\.id) == pair.map(\.id) else { throw Failure.order }
            for (strip, number) in zip(clear.strips, ids) {
                guard lifted.contains(where: { $0.ours && $0.layer == 1 && $0.id == number && $0.frame == strip.frame })
                else { throw Failure.position }
            }
            // Back to an overlapping window. Verify demotion behind
            // the foreign blocker on the same four reusable surfaces.
            try confirm(theme)
            guard surfaces.numbers == ids else { throw Failure.invalid }
            surfaces.hide()
            CATransaction.flush()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.020))
            guard try rows(child.processIdentifier).map(\.id) == pair.map(\.id) else { throw Failure.cleanup }
        }
        print("PASS · 10 press restacks, repairs and overlap returns, 160 exact edges, no activation, all withdrawn")
    }
}
