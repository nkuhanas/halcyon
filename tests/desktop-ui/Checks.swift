import AppKit
import HalcyonAppearance
import HalcyonUI
import Observation

@Observable @MainActor
private final class Example {
    var active = false
    var count = 0
    var unused = 0
}

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ reason: String) { description = reason }
}

func expect(_ condition: Bool, _ reason: String) throws {
    guard condition else { throw Failure(reason) }
}

@main @MainActor
enum Checks {
    static func main() {
        do {
            umask(0o077)
            let args = Array(CommandLine.arguments.dropFirst())
            if args.count == 3, args[0] == "emit", let id = UUID(uuidString: args[2]) {
                try send(args[1], id)
                return
            }
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: temp) }
            let app = NSApplication.shared
            try expect(app.activationPolicy() != .regular || app.setActivationPolicy(.accessory), "offscreen policy")
            if args == ["benchmark"] {
                try benchmark(temp)
                return
            }
            let save: URL?
            switch args.first {
            case "render" where args.count == 2:
                save = URL(fileURLWithPath: args[1], isDirectory: true)
            case nil: save = nil
            default: throw Failure("expected no arguments, benchmark or render DIRECTORY")
            }
            try binding()
            try lanes()
            try panels()
            try outline(save)
            try rooftops(save)
            try policy(temp)
            try delivery(temp)
            try pictures(temp, save: save)
        } catch {
            FileHandle.standardError.write(Data("FAIL · \(error)\n".utf8))
            exit(1)
        }
    }

    static func pump(_ done: () -> Bool, timeout: Duration = .seconds(3)) throws {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !done(), ContinuousClock.now < deadline {
            _ = RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.003))
        }
        try expect(done(), "observation timeout")
    }

    private static func binding() throws {
        let scope = ViewScope()
        let model = Example()
        var renders = [Int?]()
        var observations = 0
        scope.bind({
            observations += 1
            return model.active ? model.count : nil
        }, render: { renders.append($0) })
        try expect(renders == [nil], "first value may be nil")
        model.unused = 1
        model.count = 1
        model.active = true
        for i in 1...10_000 { model.count = i }
        try pump { renders.last == 10_000 }
        try expect(renders == [nil, 10_000] && observations == 2, "one latest update")
        model.count = 9
        model.count = 10_000
        try pump { observations == 3 }
        try expect(renders.count == 2, "no redraw for equal projection")
        model.active = false
        try pump { renders.count == 3 }
        model.count = 9
        model.unused = 2
        let barrier = Example()
        var barrierID = 0
        let other = ViewScope()
        other.bind({ barrier.count }) { barrierID = $0 }
        barrier.count = 1
        try pump { barrierID == 1 }
        try expect(observations == 4 && renders == [nil, 10_000, nil], "dependency set shrinks")
        var releases = [Int]()
        scope.onClose { releases.append(1) }
        scope.onClose { releases.append(2) }
        model.active = true
        scope.close()
        scope.close()
        scope.onClose { releases.append(3) }
        scope.bind({ model.unused }) { _ in releases.append(0) }
        barrier.count = 2
        try pump { barrierID == 2 }
        try expect(releases == [2, 1, 3] && observations == 4, "terminal fence before queued render")
        other.close()
        print("PASS · Swift Observation, dynamic dependencies, 10,000 writes coalesced, equality and scope release")
    }

    private static func lanes() throws {
        typealias Lane = PresentationLane<Int, String>
        var lane = Lane(capacity: 2)
        let t = ContinuousClock.now
        let expiry = t + .seconds(20)
        guard case .accepted = lane.submit("first", key: 1, now: t, after: .seconds(5), duration: .seconds(3), expires: expiry),
              case let .accepted(old) = lane.submit("show now", key: 2, now: t, duration: .seconds(4), expires: expiry)
        else { throw Failure("admission") }
        try expect(lane.visible?.key == 2 && lane.nextChange == t + .seconds(4), "delayed head cannot block")
        try expect(lane.submit("full", key: 3, now: t, duration: .seconds(1), expires: expiry) == .full, "explicit overflow")
        guard case let .replaced(next) = lane.submit("new", key: 2, now: t + .seconds(1), duration: .seconds(5), expires: expiry)
        else { throw Failure("keyed replacement") }
        var peer = Lane(capacity: 1)
        peer.submit("other host", key: 1, now: t, duration: .seconds(3), expires: expiry)
        try expect(!lane.finish(old, now: t + .seconds(1)) && !peer.finish(next, now: t + .seconds(1)),
                   "retired or cross-host release")
        try expect(lane.visible?.content == "new" && lane.nextChange == t + .seconds(4), "replacement deadline")
        try expect(lane.finish(next, now: t + .seconds(2)) && !lane.finish(next, now: t + .seconds(2)), "single terminal")
        lane.advance(to: t + .seconds(5))
        try expect(lane.visible?.key == 1 && lane.nextChange == t + .seconds(8), "deadline equality")
        lane.withdraw(1, now: t + .seconds(5))
        try expect(lane.count == 0 && lane.nextChange == nil, "cancel and idle")
        for i in 1...10_000 {
            lane.submit("bounded", key: i, now: t + .seconds(6), duration: .seconds(1), expires: expiry)
        }
        try expect(lane.count == 2, "fixed bound")
        lane.advance(to: expiry)
        try expect(lane.nextChange == nil && lane.count == 0, "past expiry never reappears")
        try expect(lane.submit("too late", key: 1, now: expiry, duration: .seconds(1), expires: expiry) == .expired,
                   "refuse stale submission")
        print("PASS · presentation queue, replacement, expiry, host ownership and 10,000 bounded admissions")
    }

    private static func panels() throws {
        let dormant = WorkspaceWindow(contentRect: CGRect(x: 0, y: 0, width: 190, height: 160),
                                      styleMask: [.titled, .closable], backing: .buffered, defer: true)
        dormant.isReleasedWhenClosed = false
        try expect(!dormant.accessibilityPerformRaise() && !dormant.isVisible && !dormant.isKeyWindow
                   && dormant.level == .normal, "an order request cannot reveal a dormant app window")
        dormant.participate(initial: .floating)
        try expect(!dormant.isVisible && dormant.level.rawValue == 1 &&
                   !dormant.accessibilityPerformRaise(), "early opt-in never orders a dormant window in")
        dormant.close()
        let home = URL(fileURLWithPath: "/fixture")
        let installed = home.appendingPathComponent("Applications/Halcyon Example.app")
        let binary = installed.appendingPathComponent("Contents/MacOS/halcyon-example")
        func suite(_ id: String, _ path: URL, _ program: URL) -> Bool {
            WorkspaceClient.matches(bundle: id, at: path, executable: program, home: home)
        }
        try expect(suite("io.halcyon.example", installed, binary)
                   && !suite("org.example", installed, binary)
                   && !suite("io.halcyon.example", installed, home.appendingPathComponent("halcyon-example"))
                   && !suite("io.halcyon.example", home, binary)
                   && !suite("io.halcyon.other", installed, binary), "only the installed suite client path matches")
        let screen = CGRect(x: -1750, y: -500, width: 1750, height: 950)
        let rail = CGRect(x: -1750, y: 416, width: 1750, height: 34)
        let size = CGSize(width: 410, height: 433)
        guard let frame = SurfacePlacement.belowRail(rail, in: screen, size: size) else { throw Failure("placement") }
        try expect(screen.contains(frame) && frame.maxY + 7 == rail.minY, "anchor below own rail")
        try expect(SurfacePlacement.belowRail(rail, in: screen, size: screen.size) == nil, "no spill")
        for role: SurfaceRole in [.rail, .popover, .notice, .transient, .prompt, .selection, .decoration] {
            let panel = SurfacePanel(frame: frame, role: role)
            try expect(!panel.isVisible && !panel.canBecomeMain && panel.styleMask.contains(.nonactivatingPanel),
                       "inactive host")
            try expect(panel.canBecomeKey == (role == .selection || role == .prompt), "key ownership")
            if role.ignoresPointer { try expect(panel.ignoresMouseEvents, "passive notice") }
            panel.close()
        }
        print("PASS · seven nonactivating host roles, key and pointer policy, negative-origin placement")
    }
}
