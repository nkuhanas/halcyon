import AppKit
import HalcyonAppearance
import HalcyonUI
import CaptureUI
import CaptureMedia

extension Checks {
    /// Exercise the actual release targets on an unattached chooser.
    /// No NSWindow, live capture session, key event or screen access.
    @MainActor
    static func modeRail(_ out: URL?) throws {
        let bounds = CGRect(origin: .zero, size: Card.launch.size)
        let view = IslandView(frame: bounds)
        var requests: [CardAction] = []
        view.action = { requests.append($0) }
        view.configure(.launch)
        let kinds: [CaptureKind] = [.still, .full, .video, .gif]
        let targets = Card.launch.buttons.filter { if case .start = $0.action { true } else { false } }
        let controls = view.subviews.compactMap { $0 as? NSButton }
        try expect(view.window == nil && targets.count == 4 && controls.count == 5, "launch controls")
        let markers = view.subviews.compactMap { $0 as? SelectorView }
        guard markers.count == 1, let marker = markers.first else { throw Failure(label: "one marker") }
        func check(_ i: Int) throws {
            let box = targets[i].rect, actual = marker.frame
            try expect(view.rail.current == kinds[i] && actual == view.rail.marker &&
                       actual.midX == box.midX && actual.minY > box.maxY && bounds.contains(actual) &&
                       !controls.contains { $0.frame.intersects(actual) } && marker.hitTest(actual.origin) == nil,
                       "upward marker tracks exactly one mode")
            try expect(targets.allSatisfy { item in controls.contains { $0.frame == item.rect } },
                       "motion changed a hit target")
        }
        func render() throws -> Data {
            guard let bmp = view.bitmapImageRepForCachingDisplay(in: bounds) else { throw Failure(label: "bitmap") }
            view.cacheDisplay(in: bounds, to: bmp)
            guard let bytes = bmp.representation(using: .png, properties: [:]) else { throw Failure(label: "png") }
            return bytes
        }
        for palette in DesktopTheme.allCases {
            view.hover = nil
            view.theme = palette
            var images = Set<Data>()
            for i in kinds.indices {
                try check(i)
                let data = try render()
                images.insert(data)
                if let out {
                    try data.write(to: out.appendingPathComponent("mode-\(palette.rawValue)-\(i).png"))
                }
                try expect(view.navigate(keyCode: 124), "right arrow")
            }
            try expect(images.count == 4 && view.navigate(keyCode: 123), "four modes and wrap")
            try check(3)
            view.hover = .start(.video)
            try check(2)
            view.hover = .close
            try check(2)
            view.hover = nil
            view.hover = .start(.still)
            try check(0)
        }
        view.hover = nil
        for i in 0..<500 { view.hover = .start(kinds[(3 * i) % 4]) }
        try check(1)
        try expect(view.navigate(keyCode: 36, repeated: true) && requests.isEmpty, "no dispatch from motion or repeat")
        try expect(view.navigate(keyCode: 36) && requests == [.start(.full)], "explicit mode")
        guard let old = controls.last, let selector = old.action else { throw Failure(label: "release control") }
        view.configure(.permission(requested: false))
        try expect(marker.superview == nil && !view.navigate(keyCode: 36), "chooser did not detach")
        _ = old.sendAction(selector, to: view)
        try expect(requests == [.start(.full)], "stale release redirected to permission")
        view.configure(.launch)
        view.disarm()
        try expect(view.subviews.isEmpty && !view.navigate(keyCode: 124), "stale chooser after teardown")
        print("PASS · one upward selector, fixed targets, wrap, 500 pointer changes, inert stale release, all themes")
    }
}
