import DesktopPresentation
import Dispatch
import Foundation
import OfflineDesktop
import OfflineMetrics

// Qualification only. Wall times cover synchronous software rasterization,
// including layout, text shaping on cache misses and hit-map generation. They
// exclude application startup, WindowServer submission and physical display.
enum Measurements {
    private struct Frames: Encodable {
        let workload: String
        let scale, warmups, count: Int
        let p50Ns, p95Ns, p99Ns, maxNs: UInt64
        let before, after: TaskSample
        let cachedLines: Int
    }

    private struct Quiet: Encodable {
        let workload: String
        let seconds, cycles: Int
        let warm, settled, after: TaskSample
        let checkpoints: [TaskSample]
        let cachedLines: Int
    }

    static func emit(_ value: some Encodable) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        print(String(decoding: try encoder.encode(value), as: UTF8.self))
    }

    private enum FramePath: String {
        case rails = "two-rails"
        case full = "full-frame"
        case playback = "step-and-render"
        case owner = "owner-click"
        case contention = "owner-click-while-agent-held"
    }

    private static func profile(_ path: FramePath, scale: Int) throws {
        let surface = try Bitmap(scale: scale)
        let app = Preview()
        let warmups = 48
        let count = 1_000
        let manual = path == .owner || path == .contention
        app.send(.scenario(path == .playback || path == .contention ? .revocation : .sandbox))
        if manual {
            for _ in 0..<23 { app.send(.next) }
            surface.draw(app)
        }
        var durations = [UInt64]()
        durations.reserveCapacity(count)

        func sample(_ i: Int) throws {
            try autoreleasepool {
                if path == .playback {
                    if app.scene.tick == app.scene.length { app.send(.reset) }
                    app.send(.next)
                } else if manual {
                    let action = Action.dispatch(.run(.resize(i.isMultiple(of: 2) ? 5 : -5)))
                    guard let button = app.targets.first(where: { $0.action == action }) else {
                        throw PreviewError("Missing resize control")
                    }
                    let point = CGPoint(x: button.frame.midX, y: button.frame.midY)
                    let prior = app.scene.displays.first?.windows.first?.frame
                    app.mouseDown(point)
                    app.mouseUp(point)
                    guard let frame = app.scene.displays.first?.windows.first?.frame, frame != prior,
                        app.scene.events.first?.status == .verified, app.scene.selectedWindow == 1,
                        app.scene.lease.active == (path == .contention),
                        app.scene.lease.outstanding == (path == .contention ? 1 : 0) else {
                        throw PreviewError("Owner click missed or changed the agent's grant")
                    }
                }
                surface.draw(app, railsOnly: path == .rails)
            }
        }

        for i in 0..<warmups { try sample(i) }
        let before = TaskSample.read()
        for i in 0..<count {
            let start = DispatchTime.now().uptimeNanoseconds
            try sample(i)
            durations.append(DispatchTime.now().uptimeNanoseconds - start)
        }
        let after = TaskSample.read()
        durations.sort()
        func rank(_ n: Int) -> UInt64 { durations[(count * n + 99) / 100 - 1] }
        try emit(Frames(workload: path.rawValue, scale: scale, warmups: warmups, count: count, p50Ns: rank(50),
                        p95Ns: rank(95), p99Ns: rank(99), maxNs: rank(100), before: before, after: after,
                        cachedLines: app.type.count))
    }

    static func benchmark() throws {
        try profile(.rails, scale: 2)
        try profile(.full, scale: 1)
        try profile(.full, scale: 2)
        try profile(.playback, scale: 2)
        try profile(.owner, scale: 2)
        try profile(.contention, scale: 2)
    }

    private struct Playback: Encodable {
        let workload: String
        let seconds, warmups, count, misses, longestRun: Int
        let p50Ns, p95Ns, p99Ns, maxNs: UInt64
        let before, after: TaskSample
        let cachedLines: Int
    }

    // Simulate the AppKit timer's 10 Hz cadence without opening a window.
    // Count late completions against absolute slots, including wakeup jitter.
    static func paced(seconds: Int) throws {
        let surface = try Bitmap(scale: 2)
        let app = Preview()
        app.send(.scenario(.revocation))
        let warmups = app.scene.length
        func frame() {
            autoreleasepool {
                if app.scene.paused {
                    app.send(.replay)
                    app.send(.tick)
                    surface.draw(app)
                } else {
                    let damage = app.advancePlayback(in: surface.size)
                    surface.draw(app, damage: damage)
                }
            }
        }
        for _ in 0..<warmups { frame() }
        let count = 10 * seconds, period: UInt64 = 100_000_000
        var durations = [UInt64]()
        durations.reserveCapacity(count)
        var misses = 0, streak = 0, longest = 0
        let before = TaskSample.read()
        var deadline = before.uptimeNs
        for n in 0..<count {
            let start = DispatchTime.now().uptimeNanoseconds
            frame()
            let finish = DispatchTime.now().uptimeNanoseconds
            durations.append(finish - start)
            guard app.scene.ownerTicks == 1 + n % warmups else { throw PreviewError("Lost owner tick") }
            deadline += period
            if finish > deadline {
                misses += 1
                streak += 1
                longest = max(longest, streak)
            } else {
                streak = 0
                Thread.sleep(forTimeInterval: Double(deadline - finish) / 1e9)
            }
        }
        let after = TaskSample.read()
        durations.sort()
        func rank(_ n: Int) -> UInt64 { durations[(count * n + 99) / 100 - 1] }
        try emit(Playback(workload: "playback-10Hz-2x", seconds: seconds, warmups: warmups,
                          count: count, misses: misses, longestRun: longest, p50Ns: rank(50), p95Ns: rank(95), p99Ns: rank(99),
                          maxNs: rank(100), before: before, after: after, cachedLines: app.type.count))
    }

    static func idle(seconds: Int, batches: Int = 1) throws {
        let surface = try Bitmap(scale: 2)
        let app = Preview()
        func cycle() throws {
            try autoreleasepool {
                app.send(.scenario(.revocation))
                for _ in 0..<26 { app.send(.next) }
                surface.draw(app)
                guard !app.scene.lease.active && app.scene.lease.widget == nil else {
                    throw PreviewError("Revocation did not release the widget")
                }
                app.send(.run(.secondary))
                guard app.scene.displays.count == 1 else { throw PreviewError("Display retained") }
                app.send(.run(.secondary))
                app.send(.run(.sourceGap))
                guard app.scene.slots.allSatisfy({ $0.occupancy == nil }) else {
                    throw PreviewError("Missed gap")
                }
                app.send(.run(.recover))
                guard app.scene.slots.allSatisfy({ $0.freshness == .current }),
                    app.scene.displays.count == 2, !app.scene.lease.active else {
                    throw PreviewError("Recovery failed")
                }
                app.send(.reset)
                surface.draw(app)
            }
        }

        for _ in 0..<24 { try cycle() }
        let warm = TaskSample.read()
        var checkpoints: [TaskSample] = []
        checkpoints.reserveCapacity(batches)
        for _ in 0..<batches {
            for _ in 0..<100 { try cycle() }
            checkpoints.append(TaskSample.read())
        }
        guard app.scene.paused else { throw PreviewError("Cannot test idle during playback") }
        let settled = TaskSample.read()
        withExtendedLifetime((surface, app)) { Thread.sleep(forTimeInterval: Double(seconds)) }
        let after = TaskSample.read()
        try emit(Quiet(workload: "idle-after-revocation", seconds: seconds, cycles: batches * 100,
                       warm: warm, settled: settled, after: after, checkpoints: checkpoints, cachedLines: app.type.count))
    }
}
