import AppKit
import Foundation
import NativeBar
import HalcyonAppearance

extension Checks {
    static func layout() throws {
        let painter = Painter()
        let first = page(1), second = page(11)
        let folded = Bank.page(Array(1...20), selected: 4, visible: [4], occupied: [1, 2, 9, 11, 20], fresh: true)
        // The laptop's other display scales. The camera housing scales with them.
        let scaled = [1024, 1147, 1352, 1800].map { width -> DisplayFrame in
            let ratio = CGFloat(width) / 1512
            return DisplayFrame(id: 55, bounds: CGRect(x: 0, y: 0, width: CGFloat(width), height: 982 * ratio), scale: 2,
                                notch: Cutout(left: (656 * ratio).rounded(.down), right: (858 * ratio).rounded(.up)))
        }
        try expect(DesktopTheme.standard == .storm && DesktopTheme.decode(nil) == .storm &&
                   DesktopTheme.decode("unsupported") == .storm, "default theme")
        for choice in DesktopTheme.allCases {
            try expect(DesktopTheme.decode(choice.rawValue) == choice, "theme round trip")
        }
        try expect(DesktopTheme.preferenceKey(profile: "one", base: "poimandres-storm") !=
                   DesktopTheme.preferenceKey(profile: "two", base: "poimandres-storm"), "profile isolation")
        let minimal = Painter(theme: .mocha, left: [.memory, .cpu, .volume], right: [.clock])
        let small = Bank.page([5, 6, 7, 8], selected: 6, visible: [6], occupied: [7], fresh: true)
        let expected: [Key] = [.module(.memory), .module(.cpu), .module(.volume),
                               .slot(5), .slot(6), .slot(7), .slot(8), .module(.clock)]
        let active: Set<Module> = [.memory, .cpu, .volume, .clock]
        try expect(ReadingJob.required(active, maintainsSleep: false) == [.quick, .audio], "provider demand")
        try expect(ReadingJob.required(active, maintainsSleep: true) == [.quick, .audio, .sleep], "sleep demand")
        try expect(ReadingJob.required(Set(Module.allCases), maintainsSleep: true) == Set(ReadingJob.allCases),
                   "all providers")
        for values in [sample(), [:]] {
            let view = minimal.layout(laptop, values: values, bank: small)
            try expect(view?.pills.map(\.key) == expected, "profile rail order and omitted controls")
        }
        let alternate = Painter(theme: .mocha)
        let paper = Painter(theme: .ivory)
        var total = 0
        for screen in [laptop, external] + scaled + stride(from: 800, through: 3840, by: 20).map({ width in
            DisplayFrame(id: 2, bounds: CGRect(x: -width, y: -640, width: width, height: 640),
                         scale: width % 3 == 0 ? 2 : 1, notch: nil)
        }) {
            for bank in [first, second, folded, .unavailable] {
                for values in [sample(), sample(maximum: true), [:]] {
                    guard let fitted = painter.layout(screen, values: values, bank: bank) else {
                        throw Failure("cannot fit \(screen.bounds.width) pt")
                    }
                    guard let classic = alternate.layout(screen, values: values, bank: bank) else {
                        throw Failure("second theme layout")
                    }
                    try expect(fitted.theme == .storm && classic.theme == .mocha &&
                               fitted.pills.map(\.hit) == classic.pills.map(\.hit) &&
                               fitted.pills.map(\.target) == classic.pills.map(\.target) &&
                               fitted.damage(since: classic) == [CGRect(origin: .zero, size: screen.rail.size)],
                               "theme changed controls or left old pixels")
                    guard let light = paper.layout(screen, values: values, bank: bank) else {
                        throw Failure("light rail")
                    }
                    try expect(light.pills.map(\.hit) == fitted.pills.map(\.hit) &&
                               light.pills.map(\.target) == fitted.pills.map(\.target) &&
                               light.dividers == fitted.dividers,
                               "palette changed geometry")
                    let pills = fitted.pills
                    // Only the narrowest laptop scale is too tight for twenty.
                    let slots = pills.filter { $0.style != nil }.count
                    try expect(slots == bank.slots.count || (screen.bounds.width == 1024 && slots == 10 &&
                               pills.contains { $0.key == .slot(4) }), "missing workspace")
                    try expect(pills.count == 11 + max(slots, 1), "missing item")
                    var right: CGFloat = 0
                    for pill in pills {
                        try expect(pill.frame.minX >= right && pill.frame.maxX <= screen.bounds.width, "overlap or clipping")
                        if let notch = screen.notch {
                            try expect(pill.frame.maxX <= notch.left || pill.frame.minX >= notch.right, "under camera")
                        }
                        right = pill.frame.maxX
                    }
                    try expect(fitted.damage(since: fitted).isEmpty, "no-op redraw")
                    total += 1
                }
            }
        }
        try expect(external.rail == CGRect(x: -1048, y: 2388, width: 2560, height: 34), "negative origin")
        guard let a = painter.layout(laptop, values: sample(), bank: first),
              let b = painter.layout(laptop, values: sample(), bank: second),
              let slot = a.pills.first(where: { $0.key == .slot(4) }) else { throw Failure("slot") }
        for (layout, start) in [(a, 1), (b, 11)] {
            let modules: [Destination] = [.volume(11), .openVPN, .clip, .sleep(disabled: true), .about, .memory]
            let required = Set(modules + (start..<(start + 10)).map(Destination.workspace))
            var released = Set<Destination>()
            for pill in layout.pills {
                let point = CGPoint(x: pill.frame.midX, y: pill.frame.midY)
                let held = Gesture(in: layout, at: point, generation: 15)
                let target = held?.release(in: layout, at: point, generation: 15)
                try expect(target == pill.target, "a local release disagreed with its visible control")
                try expect(held?.release(in: layout, at: point, generation: 16) == nil, "stale local release")
                if let target { released.insert(target) }
            }
            try expect(released == required, "missing rollback, hardware or navigation control")
        }
        guard let fallback = painter.layout(laptop, values: [:], bank: .unavailable) else {
            throw Failure("missing fallback")
        }
        let safe = Set(fallback.pills.compactMap(\.target))
        try expect(safe == [.volume(nil), .openVPN, .clip, .about, .memory], "lost rollback or armed an unknown target")
        let p = CGPoint(x: slot.frame.midX, y: 17)
        let press = Gesture(in: a, at: p, generation: 4)
        try expect(press?.release(in: a, at: p, generation: 4) == .workspace(4), "local release")
        try expect(press?.stillValid(in: a, generation: 4) == true &&
                   press?.stillValid(in: b, generation: 4) == false &&
                   press?.stillValid(in: a, generation: 5) == false, "stale press remained armed")
        try expect(press?.release(in: b, at: p, generation: 4) == nil, "redirected release after bank change")
        try expect(press?.release(in: a, at: p, generation: 5) == nil, "old generation after reconnect or stop")
        try expect(press?.release(in: a, at: .zero, generation: 4) == nil, "dragged release")
        var changed = sample()
        changed[.cpu] = .cpu(29)
        changed[.volume] = .volume(Output(device: 22, percent: 38, muted: false, canMute: true, canAdjust: true))
        guard let c = painter.layout(laptop, values: changed, bank: first),
              let audio = a.pills.first(where: { $0.key == .module(.volume) }) else { throw Failure("audio") }
        let point = CGPoint(x: audio.frame.midX, y: audio.frame.midY)
        let down = Gesture(in: a, at: point, generation: 4)
        try expect(down?.release(in: c, at: point, generation: 4) == nil, "changed output device")
        try expect(c.damage(since: a).count == 2, "unexpected full repaint")
        guard let stress = painter.layout(laptop, values: sample(maximum: true), bank: first)
        else { throw Failure("stress indicators") }
        let ink = DesktopTheme.storm.colors
        let normal: [Module: UInt32] = [.cpu: ink.yellow, .memory: ink.yellow, .gpu: ink.peach, .disk: ink.subtle,
                                       .volume: ink.green, .network: ink.blue, .vpn: ink.green, .clip: ink.red, .sleep: ink.peach,
                                       .battery: ink.green, .clock: ink.lavender]
        try expect(a.dividers.count == 10, "flat rail dividers")
        for (key, tint) in normal {
            try expect(a.pills.first { $0.key == .module(key) }?.color == tint, "lost meter color")
        }
        for key in [Module.cpu, .memory, .gpu, .disk] {
            try expect(stress.pills.first { $0.key == .module(key) }?.color == ink.red, "pressure tint")
        }
        try backing(painter, [a, c, b, c, stress, fallback, a], audio: audio)
        try expect(Backing(DisplayFrame(id: 7, bounds: CGRect(x: 0, y: 0, width: 32_768, height: 500),
                                        scale: 2, notch: nil)) == nil, "unbounded backing width")
        print("PASS · \(total) layouts in each of three themes, cutout, negative origin, hit identity, narrow widths, release fences, partial redraw")
    }

    // Compare every damaged image with an independent full paint, and
    // retain the very first frame across edits to catch accidental aliasing.
    private static func backing(_ painter: Painter, _ frames: [Layout], audio: Pill) throws {
        guard let backing = Backing(laptop), let first = frames.first,
              let initial = backing.image(first, painter: painter) else { throw Failure("initial frame") }
        func bytes(_ image: CGImage?) throws -> Data {
            guard let pixels = image?.dataProvider?.data else { throw Failure("missing pixels") }
            return pixels as Data
        }
        let saved = try bytes(initial)
        var previous = first
        for next in frames {
            for area in next.damage(since: previous) { backing.invalidate(area) }
            let fresh = Backing(laptop)
            try expect(try bytes(backing.image(next, painter: painter)) == bytes(fresh?.image(next, painter: painter)),
                       "a partial update differs from a fresh frame")
            try expect(!backing.needsPaint, "dirty state survived paint")
            previous = next
        }
        for pressed in [false, true] {
            backing.invalidate(audio.hit)
            let key = pressed ? audio.key : nil
            let result = backing.image(first, painter: painter, hover: audio.key, pressed: key)
            let whole = Backing(laptop)?.image(first, painter: painter, hover: audio.key, pressed: key)
            try expect(try bytes(result) == bytes(whole) && bytes(result) != saved, "gesture pixels")
        }
        backing.invalidate(audio.hit)
        guard let clock = first.pills.first(where: { $0.key == .module(.clock) }) else { throw Failure("clock") }
        backing.invalidate(clock.hit)
        try expect(try bytes(backing.image(first, painter: painter, open: clock.key)) ==
                   bytes(Backing(laptop)?.image(first, painter: painter, open: clock.key)), "open panel damage")
        backing.invalidate(clock.hit)
        try expect(try bytes(backing.image(first, painter: painter)) == saved && bytes(initial) == saved,
                   "stuck highlight or changed published image")
        print("PASS · incremental and full pixels agree for label changes, hover, press, release and bank swap")
    }

    static func render(to directory: URL, theme: DesktopTheme = .standard) throws {
        if theme == .standard {
            for option in DesktopTheme.allCases where option != .standard {
                try render(to: directory.appendingPathComponent(option.rawValue), theme: option)
            }
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let painter = Painter(theme: theme)
        let first = page(1), second = page(11)
        for (name, surface, bank, values) in [
            ("built-in", laptop, first, sample()),
            ("external", external, second, sample()),
            ("second-bank", laptop, second, sample(maximum: true)),
            ("folded", laptop, Bank.page(Array(1...20), selected: 4, visible: [4], occupied: [1, 2, 9, 11, 20], fresh: true), sample()),
            ("stale", laptop, first.stale, [:]),
            ("compact", DisplayFrame(id: 5, bounds: CGRect(x: 0, y: 0, width: 920, height: 720), scale: 1, notch: nil),
             second, sample(maximum: true))] {
            guard let layout = painter.layout(surface, values: values, bank: bank) else { throw Failure("layout") }
            let scale = surface.scale
            let width = Int(surface.bounds.width * scale), height = Int(Layout.height * scale)
            guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { throw Failure("bitmap") }
            cg.scaleBy(x: scale, y: scale)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
            painter.draw(layout, dirty: CGRect(origin: .zero, size: surface.rail.size))
            NSGraphicsContext.restoreGraphicsState()
            guard let reference = cg.makeImage(),
                  let image = Backing(surface)?.image(layout, painter: painter),
                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
                  png == NSBitmapImageRep(cgImage: reference).representation(using: .png, properties: [:])
            else { throw Failure("export") }
            try png.write(to: directory.appendingPathComponent(name + ".png"), options: .atomic)
            print("RENDER · \(name) \(width)×\(height) · density \(layout.density)")
        }
    }
}
