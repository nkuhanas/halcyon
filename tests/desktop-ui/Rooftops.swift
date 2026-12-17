import AppKit
import HalcyonAppearance
import HalcyonUI

extension Checks {
    static func rooftops(_ save: URL?) throws {
        for theme in DesktopTheme.allCases {
            for part in RooftopsArt.Part.allCases {
                guard let art = RooftopsArt.image(part, theme: theme),
                      let pixels = art.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                    throw Failure("missing embedded artwork")
                }
                try expect(art === RooftopsArt.image(part, theme: theme) &&
                           pixels.width > 200 && pixels.height >= 84, "unbounded or empty artwork")
            }
            let view = SelectorView(theme: theme, direction: .up, size: 24)
            view.point(at: CGPoint(x: 63, y: 121), theme: theme)
            try expect(view.frame == CGRect(x: 51, y: 109, width: 24, height: 24) &&
                       view.hitTest(view.frame.origin) == nil && !view.isAccessibilityElement(), "decorative selector")
            let sample = MarkSample(theme)
            let reduced = try image(sample)
            sample.time = 0
            let start = try image(sample)
            try expect(start != reduced, "static selector")
            sample.time = 1.2
            let quarter = try image(sample)
            try expect(quarter != start && quarter != reduced, "axial rotation")
            sample.time = 0
            try expect(try image(sample) == start, "deterministic selector")
            sample.time = nil
            try expect(try image(sample) == reduced, "reduced motion restores a stationary mark")
            if let save {
                try start.write(to: save.appendingPathComponent("mark-\(theme.rawValue).png"))
            }
        }
        print("PASS · embedded title, etching and rail, noninteractive selectors, deterministic still and roll")
    }
}

@MainActor
private final class MarkSample: NSView {
    let theme: DesktopTheme
    var time: TimeInterval? { didSet { needsDisplay = true } }
    init(_ theme: DesktopTheme) {
        self.theme = theme
        super.init(frame: CGRect(x: 0, y: 0, width: 240, height: 120))
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let palette = PanelPalette(theme)
        palette.drawPanel(bounds)
        SelectorMark.draw(in: CGRect(x: 0, y: 0, width: 120, height: 120),
                          toward: .right, theme: theme, elapsed: time)
        SelectorMark.draw(in: CGRect(x: 120, y: 0, width: 120, height: 120),
                          toward: .up, theme: theme, elapsed: time)
    }
}
