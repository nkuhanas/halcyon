// Separate profiling run. Keep individual frame samples in memory and emit
// only synthetic cost distributions. Never enter a window or event loop.
import CoreGraphics
import Darwin
import DesktopPresentation
import Dispatch
import Foundation
import OfflineDesktop

private struct Frame {
    let full: Bool
    let reduce, draw, total, cpu, text, shape, areaPPM: UInt64
    let lines: Int
}

private struct Series: Encodable {
    let p50, p95, p99, max: UInt64
    init(_ values: [UInt64]) {
        let sorted = values.sorted()
        func rank(_ n: Int) -> UInt64 { sorted[(sorted.count * n + 99) / 100 - 1] }
        p50 = rank(50)
        p95 = rank(95)
        p99 = rank(99)
        max = rank(100)
    }
}

private struct Group: Encodable {
    let count, textDraws: Int
    let reduceNs, drawNs, totalNs, threadCPUNs, textNs, shapeNs, areaPPM: Series

    init(_ frames: [Frame]) {
        count = frames.count
        textDraws = frames.reduce(0) { $0 + $1.lines }
        reduceNs = Series(frames.map(\.reduce))
        drawNs = Series(frames.map(\.draw))
        totalNs = Series(frames.map(\.total))
        threadCPUNs = Series(frames.map(\.cpu))
        textNs = Series(frames.map(\.text))
        shapeNs = Series(frames.map(\.shape))
        areaPPM = Series(frames.map(\.areaPPM))
    }
}

private struct Report: Encodable {
    let warmups, hz, scale, misses, slowestCount, slowestFull: Int
    let all, full, partial: Group
}

@main
private enum FrameCosts {
    private static var now: UInt64 { DispatchTime.now().uptimeNanoseconds }

    static func main() throws {
        let check = CommandLine.arguments.dropFirst().elementsEqual(["check"])
        guard check || CommandLine.arguments.count == 1 else { throw PreviewError("Expected no arguments or check") }
        let surface = try Bitmap(scale: 2)
        let bounds = CGRect(origin: .zero, size: surface.size)
        let app = Preview()
        app.send(.scenario(.revocation))
        let length = app.scene.length
        let count = check ? length : 6_000
        let period: UInt64 = 100_000_000
        var samples: [Frame] = []
        samples.reserveCapacity(count)
        var deadline: UInt64 = 0
        var misses = 0

        // Each new cycle begins with a full redraw. Profile exactly the same
        // sequence as Measurements.paced, including reset, clipping and flush.
        for index in -length..<count {
            if index == 0 {
                app.type.startProfile()
                deadline = now
            }
            let before = app.type.profile
            var damage: [CGRect]?
            let cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            let start = now
            let committedAt = autoreleasepool {
                if app.scene.paused {
                    app.send(.replay)
                    app.send(.tick)
                } else {
                    damage = app.advancePlayback(in: surface.size)
                }
                let reduced = now
                surface.draw(app, damage: damage)
                return reduced
            }
            let end = now
            let used = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpu
            guard index >= 0 else { continue }
            guard let before, let after = app.type.profile, app.scene.inputs.delivered == index % length + 1
            else { throw PreviewError("Preview lost a scheduled delivery") }
            // Sum requested regions, capping overlap at the canvas area.
            let fraction = damage?.reduce(CGFloat.zero) { sum, rect in
                let clipped = rect.intersection(bounds)
                if clipped.isNull { return sum }
                return sum + clipped.width * clipped.height / (bounds.width * bounds.height)
            } ?? 1
            samples.append(Frame(
                full: damage == nil, reduce: committedAt - start, draw: end - committedAt, total: end - start,
                cpu: used, text: after.textNs - before.textNs, shape: after.shapeNs - before.shapeNs,
                areaPPM: UInt64((min(fraction, 1) * 1_000_000).rounded()),
                lines: after.textDraws - before.textDraws))
            if !check {
                deadline += period
                if end > deadline { misses += 1 }
                let recorded = now
                if recorded < deadline { Thread.sleep(forTimeInterval: Double(deadline - recorded) / 1e9) }
            }
        }
        let full = samples.filter(\.full), partial = samples.filter { !$0.full }
        guard !full.isEmpty, partial.count >= count * 3 / 4 else { throw PreviewError("Invalid damage coverage") }
        let tail = samples.sorted { $0.total > $1.total }.prefix(count / 100)
        let report = Report(
            warmups: length, hz: check ? 0 : 10, scale: 2, misses: misses,
            slowestCount: tail.count, slowestFull: tail.count(where: \.full),
            all: Group(samples), full: Group(full), partial: Group(partial))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        print(String(decoding: try encoder.encode(report), as: UTF8.self))
    }
}
