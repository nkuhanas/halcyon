import AppKit
import HalcyonUI
import CaptureMedia
import CaptureUI
import Foundation
import SuiteModel

struct Failure: Error { let label: String }
func expect(_ result: Bool, _ message: String) throws {
    if !result { throw Failure(label: message) }
}
func rejects(_ message: String, _ block: () throws -> Void) throws {
    do { try block() } catch { return }
    throw Failure(label: message)
}

@main
struct Checks {
    @MainActor static func main() async {
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            if args.count == 2, args[0] == "stop-peer" {
                if case .stopSent = try CaptureGate.enter(nil, in: URL(fileURLWithPath: args[1])) { return }
                throw Failure(label: "stop not sent")
            }
            if args.count == 2, args[0] == "dead-peer" {
                guard case .acquired(let gate) = try CaptureGate.enter(.video, in: URL(fileURLWithPath: args[1])) else {
                    throw Failure(label: "could not hold")
                }
                withExtendedLifetime(gate) { _exit(0) }
            }
            if args.count == 2, args[0] == "save-peer" {
                guard try ClipGate.save(ClipStore.lock, in: URL(fileURLWithPath: args[1])) == 1 else { throw Failure(label: "save peer") }
                return
            }
            if args.count == 2, args[0] == "toggle-peer" {
                guard try ClipGate.toggle(ClipStore.lock, in: URL(fileURLWithPath: args[1])) == nil else { throw Failure(label: "toggle peer") }
                return
            }
            if args.first == "benchmark" {
                try await bench(Array(args.dropFirst()))
                return
            }
            guard args.isEmpty || (args.count == 2 && args[0] == "verify") else { throw Failure(label: "invalid input") }
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: temp) }
            let out = args.isEmpty ? nil : URL(fileURLWithPath: args[1])
            try geometry()
            try controls()
            try modeRail(out)
            try await gates(temp)
            try clipRing()
            try await clipGate(temp)
            try await clipMovie(temp)
            try lifecycle()
            try await media(temp, out)
            try Render.check(out)
            print("PASS · three palettes, compact and expanded states, synthetic render round trip")
        } catch {
            FileHandle.standardError.write(Data("FAIL · \(error)\n".utf8))
            exit(1)
        }
    }

    static func geometry() throws {
        try checkWindowPicks()
        try expect(CaptureLayers.omit("io.halcyon.wm") && CaptureLayers.omit("io.halcyon.capture") &&
                   !CaptureLayers.omit(nil) && !CaptureLayers.omit("io.halcyon.wm2") &&
                   !CaptureLayers.omit("io.halcyon.bar"), "only private overlay apps")
        let upper = Surface(id: 8, frame: CGRect(x: -1048, y: 982, width: 2560, height: 1440), scale: 1)
        let main = Surface(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), scale: 2)
        let screens = [main, upper]
        try expect(try Surface.under(CGPoint(x: -520, y: 984), in: screens) == upper, "negative origin")
        try expect(try Surface.under(CGPoint(x: 0, y: 981), in: screens) == main, "main bounds")
        try expect(try Surface.under(CGPoint(x: 0, y: 982), in: screens) == upper, "seam")
        try rejects("ambiguous screen") { _ = try Surface.under(.zero, in: [main, main]) }
        try rejects("no such display") { _ = try Surface.under(CGPoint(x: 0, y: -1), in: screens) }
        try expect(try main.plan(.full, main.bounds).output == Pixels(3024, 1964), "full scale")
        let odd = CGRect(x: 150, y: 40, width: 351, height: 157)
        let output = try upper.plan(.video, odd)
        try expect(output.rect == odd && output.output == Pixels(352, 158) && output.content == Pixels(351, 157),
                   "padding may not extend crop")
        try expect(try main.plan(.still, odd).output == Pixels(702, 314), "Retina selection")
        try expect(try upper.plan(.gif, upper.bounds).output == Pixels(800, 450), "GIF fit")
        try rejects("full rectangle mismatch") { _ = try main.plan(.full, odd) }
        for bad in [CGRect.zero, CGRect(x: -1, y: 0, width: 150, height: 15), CGRect.infinite,
                    CGRect(x: 2544, y: 1400, width: 20, height: 70)] {
            try rejects("unsafe geometry") { _ = try upper.plan(.still, bad) }
        }
        let anchor = IslandAnchor(screen: main.frame, inset: 32,
                                  left: CGRect(x: 0, y: 950, width: 651, height: 32),
                                  right: CGRect(x: 861, y: 950, width: 651, height: 32))
        let floating = IslandAnchor(screen: upper.frame, inset: 0, left: nil, right: nil)
        try expect(anchor.attached && !floating.attached, "cutout")
        let cards: [Card] = [.launch, .permission(requested: false), .permission(requested: true),
            .message(title: "", detail: ""), .working(""),
            .recording(kind: .video, elapsed: 14400, detail: "", expanded: true),
            .recording(kind: .gif, elapsed: 59, detail: "", expanded: false),
            .saved(title: "", detail: "", preview: nil, format: "gif"),
            .saved(title: "", detail: "", preview: nil, format: "mp4"),
            .saved(title: "", detail: "", preview: nil, format: "png")]
        for card in cards {
            if case .saved(_, _, _, let format) = card {
                let operations = card.buttons.map(\.action)
                try expect(operations == [.close] + (format == "gif" ? [] : [.edit]) + [.copyPath, .markdown, .open, .reveal]
                               + (format == "png" ? [.copyPNG] : []),
                           "every saved format can be revealed without opening the media")
            }
            let builtIn = anchor.place(card.size)
            let external = floating.place(card.size)
            try expect(main.frame.contains(builtIn) && upper.frame.contains(external) &&
                       builtIn.midX == main.frame.midX && builtIn.maxY <= main.frame.maxY - 34 &&
                       external.maxY <= upper.frame.maxY - 34, "rail protected")
            let targets = card.buttons.map(\.rect)
            for (i, box) in targets.enumerated() {
                try expect(CGRect(origin: .zero, size: card.size).contains(box) &&
                           !targets.prefix(i).contains(where: { $0.intersects(box) }), "button overlap")
            }
        }
        print("PASS · display under pointer, negative origin, seam, scale, crop, odd video padding and notch placement")
    }

    static func controls() throws {
        let screen = Surface(id: 2, frame: CGRect(x: -550, y: 0, width: 1100, height: 720), scale: 2)
        var item = Selection(.video, screen: screen)
        item.begin(CGPoint(x: 300, y: 300))
        try expect(item.end(CGPoint(x: -80, y: -20)) && item.rect == CGRect(x: 0, y: 0, width: 300, height: 300),
                   "backwards drag stops at display edge")
        item.begin(CGPoint(x: 50, y: 50))
        try expect(item.end(CGPoint(x: 1300, y: 2000)) && item.rect?.origin == CGPoint(x: 800, y: 420), "move")
        item.begin(CGPoint(x: 800, y: 420))
        try expect(item.end(CGPoint(x: 760, y: 390)) && item.rect?.size == CGSize(width: 340, height: 330), "corner")
        item.nudge(x: -10, y: -1)
        try expect(item.ready && !item.audio && item.rect?.minX == 750, "nudge and audio default")
        item.toggleAudio()
        try expect(item.audio && !Selection(.video, screen: screen).audio, "per-take audio")
        var tested = 0
        for mode in [CaptureKind.gif, .video] {
            for y in stride(from: 0, to: 682, by: 7) {
                for x in [0, 10, 374, 940, 1070] {
                    var edit = Selection(mode, screen: screen)
                    edit.begin(CGPoint(x: x, y: y))
                    try expect(edit.end(CGPoint(x: x + 375, y: y + 202)), "invalid crop")
                    if mode == .gif { edit.toggleAudio(); try expect(!edit.audio, "no GIF audio") }
                    var rects = [CGRect]()
                    for (button, rect) in edit.buttons {
                        try expect(edit.hit(CGPoint(x: rect.midX, y: rect.midY)) == button && screen.bounds.contains(rect),
                                   "button bounds")
                        rects.append(rect)
                    }
                    guard let badge = edit.badge, let hint = edit.hintFrame else { throw Failure(label: "missing guide") }
                    rects += [badge, hint]
                    for (i, rect) in rects.enumerated() {
                        try expect(!rects.prefix(i).contains(where: { $0.intersects(rect) }), "selection label overlap")
                    }
                    tested += 1
                }
            }
        }
        print("PASS · \(tested) recording selectors, move, resize, nudge, labels, audio and cancellation boundaries")
    }

    static func lifecycle() throws {
        typealias E = RecordingState.Event
        for order in [[E.writerStarted, .streamStarted], [.streamStarted, .writerStarted]] {
            for index in 0...2 {
                var events = order
                events.insert(.stop, at: index)
                var record = RecordingState()
                let actions = (events + [.stop, .stop, .fileClosed, .failed, .fileClosed]).map { record.receive($0) }
                try expect(actions.filter { $0 == .showTimer }.count == (index == 2 ? 1 : 0), "premature timer")
                try expect(actions.filter { $0 == .stopStream }.count == 1 && actions.filter { $0 == .checkFile }.count == 1 &&
                           !actions.contains(.abort) && record.terminal, "one finalization")
            }
        }
        var stalled = RecordingState()
        try expect(stalled.receive(.failed) == .abort && stalled.receive(.fileClosed) == .none &&
                   stalled.receive(.streamStarted) == .none, "late callbacks")
        print("PASS · every start/stop ordering, duplicate stops, failed and late writer callbacks")
    }
}

private func checkWindowPicks() throws {
    typealias Row = [CFString: Any]
    func row(_ pid: pid_t, level: Int, number: UInt32 = 1, size: Int = 100) -> Row {
        [kCGWindowOwnerPID: pid, kCGWindowNumber: number, kCGWindowLayer: level, kCGWindowAlpha: 1.0,
         kCGWindowBounds: CGRect(x: 0, y: 0, width: size, height: size).dictionaryRepresentation]
    }
    func pick(_ rows: [Row], x: Int = 8) -> WindowPick? {
        WindowPick.choose(at: CGPoint(x: x, y: 8), in: rows, ignoring: 41) { pid, _ in
            switch pid {
            case 42: ("io.halcyon.wm", false)
            case 43: ("io.halcyon.example", true)
            default: (nil, false)
            }
        }
    }
    let overlay = row(41, level: 1), strip = row(42, level: 1)
    let pinned = row(43, level: 1), tile = row(44, level: 0, number: 2, size: 300)
    let rows = [overlay, strip, pinned, tile]
    guard let first = pick(rows), let nearby = pick(rows, x: 50),
          let lowered = pick([row(43, level: 0), tile]) else { throw Failure(label: "missing pick") }
    try expect(first.pid == 43 && first.layer == .floating && first.matches(nearby)
               && !first.matches(lowered) && pick(rows, x: 110)?.pid == 44,
               "pinned window, exposed tile and layer fence from pointer down to release")
    try expect(pick([row(45, level: 1), tile]) == nil && pick([row(43, level: 1, size: 14), tile]) == nil,
               "unknown or undersized float cannot expose the tile behind it")
    print("PASS · captured pick honors workspace floats, outline exclusion and changed levels")
}
