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
        try terminalPalettes()
        print("PASS · embedded title, etching and rail, noninteractive selectors, deterministic still and roll")
    }

    /// Every theme sets a terminal's text, background, cursor and 16 colours, and each colour `hal` writes with is legible.
    private static func terminalPalettes() throws {
        func light(_ hex: String) -> Double {
            let value = UInt32(hex.dropFirst(), radix: 16)!
            let weights: [(shift: UInt32, weight: Double)] = [(16, 0.2126), (8, 0.7152), (0, 0.0722)]
            return weights.reduce(0) { sum, part in
                let level = Double(value >> part.shift & 0xff) / 255
                return sum + part.weight * (level <= 0.04045 ? level / 12.92 : pow((level + 0.055) / 1.055, 2.4))
            }
        }
        for theme in DesktopTheme.allCases {
            let set = theme.terminalPalette.components(separatedBy: "\u{1b}\\").dropLast().map { String($0.dropFirst(2)) }
            var colour: [String: String] = [:]
            for entry in set {
                let parts = entry.components(separatedBy: ";#")
                colour[parts[0]] = "#" + parts[1]
            }
            try expect(colour.count == 19 && colour.values.allSatisfy { $0.count == 7 && $0.hasPrefix("#") }, "terminal palette")
            let ground = light(colour["11"]!)
            for name in ["10"] + (1...15).map({ "4;\($0)" }) {
                let ink = light(colour[name]!)
                try expect((max(ink, ground) + 0.05) / (min(ink, ground) + 0.05) >= 3, "\(theme) \(name) on the background")
            }
        }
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
