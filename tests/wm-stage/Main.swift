import AppKit
import Darwin
import HalcyonAppearance

private extension NSColor {
    convenience init(argb v: UInt32) {
        self.init(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255,
                  blue: CGFloat(v & 255) / 255, alpha: 1)
    }
}

@MainActor private final class Sample: NSView {
    let index: Int
    let palette = DesktopTheme.selected.colors

    init(_ index: Int) {
        self.index = index
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { nil }
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor(argb: index == 0 ? palette.crust : palette.base).setFill()
        bounds.fill()
        let accent = NSColor(argb: index == 0 ? palette.green : palette.blue)
        let middle = bounds.midY
        func text(_ value: String, _ size: CGFloat, _ y: CGFloat, _ color: NSColor, _ weight: NSFont.Weight) {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color,
            ]
            let label = value as NSString
            let extent = label.size(withAttributes: attributes)
            label.draw(at: CGPoint(x: bounds.midX - extent.width / 2, y: y - extent.height / 2),
                       withAttributes: attributes)
        }
        text("H A L C Y O N    /    W M", 12, middle + 82, NSColor(argb: palette.subtle), .semibold)
        let side = min(52, bounds.width * 0.12)
        for i in 0...1 {
            (index == i ? accent : NSColor(argb: palette.track)).setFill()
            NSBezierPath(roundedRect: CGRect(x: bounds.midX + (i == 0 ? -side - 3 : 3),
                                              y: middle - 30, width: side, height: side * 1.4),
                         xRadius: 6, yRadius: 6).fill()
        }
        text("Window \(index + 1)", 22, middle - 70, NSColor(argb: palette.text), .semibold)
        text("Temporary layout test", 14, middle - 99, NSColor(argb: palette.subtle), .regular)
    }
}

// A separate application with two ordinary resizable AX windows. It has
// no dependency on the writer, no AX calls and no keyboard or pointer code.
@main
@MainActor
enum TrialWindows {
    private static var windows: [NSWindow] = []
    private static var until: UInt64 = 0

    static func main() {
        guard Array(CommandLine.arguments.dropFirst()) == ["--disposable"], getppid() > 1,
              let own = Bundle.main.executableURL?.resolvingSymlinksInPath() else { exit(64) }
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(getppid(), &buffer, UInt32(buffer.count)) > 0,
              String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                == own.deletingLastPathComponent().appendingPathComponent("halcyon-wm").path else { exit(64) }
        signal(SIGPIPE, SIG_IGN)
        let app = NSApplication.shared
        guard app.setActivationPolicy(.accessory) else { exit(65) }
        until = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) + 16_000_000_000
        DispatchQueue.main.async {
            guard write(STDOUT_FILENO, "ready\n", 6) == 6 else { exit(1) }
            _ = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { _ in
                MainActor.assumeIsolated { check() }
            }
        }
        app.run()
    }

    private static func check() {
        if getppid() == 1 || clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) >= until { exit(1) }
        var byte: UInt8 = 0
        let n = recv(STDIN_FILENO, &byte, 1, MSG_DONTWAIT)
        if n < 0 && (errno == EAGAIN || errno == EINTR) { return }
        if n == 0 { exit(0) }
        guard n == 1, byte == 1, windows.isEmpty,
              let screen = NSScreen.screens.first(where: { s in
                  guard let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else {
                      return false
                  }
                  return CGDisplayIsBuiltin(id) != 0
              }) ?? NSScreen.screens.first else { exit(66) }
        for index in 0...1 {
            let bounds = screen.visibleFrame
            let frame = CGRect(x: bounds.midX + (index == 0 ? -360 : 8),
                               y: bounds.midY - 165, width: 352, height: 330)
            let panel = NSWindow(contentRect: frame,
                                 styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                                 backing: .buffered, defer: false)
            panel.isRestorable = false
            panel.isReleasedWhenClosed = false
            panel.animationBehavior = .none
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.appearance = NSAppearance(named: .darkAqua)
            panel.contentView = Sample(index)
            panel.setFrame(frame, display: false)
            panel.orderFrontRegardless()
            windows.append(panel)
        }
        guard write(STDOUT_FILENO, "shown\n", 6) == 6 else { exit(1) }
    }
}
