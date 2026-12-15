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

    private static func emit(_ value: some Encodable) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        print(String(decoding: try encoder.encode(value), as: UTF8.self))
    }

    private static func profile(_ workload: String, scale: Int, railsOnly: Bool, stepping: Bool) throws {
        let surface = try Bitmap(scale: scale)
        let app = Preview()
        let warmups = 48
        let count = 1_000
        app.send(.scenario(stepping ? .revocation : .sandbox))
        var durations = [UInt64]()
        durations.reserveCapacity(count)

        func sample() {
            autoreleasepool {
                if stepping {
                    if app.scene.tick == app.scene.length { app.send(.reset) }
                    app.send(.next)
                }
                surface.draw(app, railsOnly: railsOnly)
            }
        }

        for _ in 0..<warmups { sample() }
        let before = TaskSample.read()
        for _ in 0..<count {
            let start = DispatchTime.now().uptimeNanoseconds
            sample()
            durations.append(DispatchTime.now().uptimeNanoseconds - start)
        }
        let after = TaskSample.read()
        durations.sort()
        func rank(_ n: Int) -> UInt64 { durations[(count * n + 99) / 100 - 1] }
        try emit(Frames(workload: workload, scale: scale, warmups: warmups, count: count, p50Ns: rank(50),
                        p95Ns: rank(95), p99Ns: rank(99), maxNs: rank(100), before: before, after: after,
                        cachedLines: app.type.count))
    }

    static func benchmark() throws {
        try profile("two-rails", scale: 2, railsOnly: true, stepping: false)
        try profile("full-frame", scale: 1, railsOnly: false, stepping: false)
        try profile("full-frame", scale: 2, railsOnly: false, stepping: false)
        try profile("step-and-render", scale: 2, railsOnly: false, stepping: true)
    }

    private struct Playback: Encodable {
        let workload: String
        let seconds, warmups, count, misses: Int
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
                if app.scene.paused { app.send(.replay) }
                app.send(.tick)
                surface.draw(app)
            }
        }
        for _ in 0..<warmups { frame() }
        let count = 10 * seconds, period: UInt64 = 100_000_000
        var durations = [UInt64]()
        durations.reserveCapacity(count)
        var misses = 0
        let before = TaskSample.read()
        var deadline = before.uptimeNs
        for n in 0..<count {
            let start = DispatchTime.now().uptimeNanoseconds
            frame()
            let finish = DispatchTime.now().uptimeNanoseconds
            durations.append(finish - start)
            guard app.scene.ownerTicks == 1 + n % warmups else { throw PreviewError("Lost owner tick") }
            deadline += period
            if finish > deadline { misses += 1 }
            else { Thread.sleep(forTimeInterval: Double(deadline - finish) / 1e9) }
        }
        let after = TaskSample.read()
        durations.sort()
        func rank(_ n: Int) -> UInt64 { durations[(count * n + 99) / 100 - 1] }
        try emit(Playback(workload: "playback-10Hz-2x", seconds: seconds, warmups: warmups,
                          count: count, misses: misses, p50Ns: rank(50), p95Ns: rank(95), p99Ns: rank(99),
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
