import CoreGraphics
import DesktopPresentation
import Dispatch
import Foundation
import OfflineMetrics
import ShadowPlanning

// Isolate redraw and shaping costs without timing a window, a provider,
// hardware presentation or any native event. The receipt, paint and submit
// markers in the real app have a separate, manually exercised clock.
extension Measurements {
    private struct Distribution: Encodable {
        let p50Ns, p95Ns, p99Ns, maxNs: UInt64
        init(_ values: [UInt64]) {
            let ordered = values.sorted()
            func rank(_ p: Int) -> UInt64 { ordered[(p * ordered.count + 99) / 100 - 1] }
            p50Ns = rank(50)
            p95Ns = rank(95)
            p99Ns = rank(99)
            maxNs = rank(100)
        }
    }

    private struct Work: Encodable {
        let workload: String
        let scale, warmups, count, fullFrames, partialFrames, damagePPM, textDraws, shapedLines, cachedLines: Int
        let before, after: TaskSample
        let total, reduce, draw, text, shape, clockPair: Distribution
    }

    private enum Redraw: String, CaseIterable {
        case full = "playback-full-2x"
        case adaptive = "playback-damage-2x"
        case draft = "shadow-resize-2x"
        case draftDamage = "shadow-resize-damage-2x"
    }

    static func profile() throws {
        for mode in Redraw.allCases { try profile(mode) }
    }

    private static func profile(_ mode: Redraw) throws {
        let count = 1_200
        let warmups = 120
        let scale = 2
        let bitmap = try Bitmap(scale: scale)
        let runner = Checks(canvas: bitmap, supportsShadow: true)
        let preview = runner.view
        bitmap.draw(preview)
        if mode == .draft || mode == .draftDamage {
            try runner.click(.open(.source))
            try runner.click(.mode(.fixture))
            guard let rows = preview.shadow?.scene.snapshot?.windows.filter(\.eligible), rows.count >= 2 else {
                throw PreviewError("Missing planner candidates")
            }
            for item in rows.prefix(2) { try runner.click(.plan(.toggle(item.id))) }
            try runner.click(.plan(.split(.right)))
        } else {
            preview.send(.scenario(.revocation))
        }

        let originalWidth = preview.shadow?.scene.rows.first?.proposed?.width
        let bounds = CGRect(origin: .zero, size: bitmap.size)
        var clock = [UInt64](), total = [UInt64](), commit = [UInt64](), draw = [UInt64]()
        var text = [UInt64](), shape = [UInt64]()
        var area: CGFloat = 0
        var partial = 0
        let surface = bounds.width * bounds.height
        for _ in 0..<count {
            let start = DispatchTime.now().uptimeNanoseconds
            clock.append(DispatchTime.now().uptimeNanoseconds - start)
        }
        func frame(_ i: Int, measured: Bool) throws {
            try autoreleasepool {
                var damage: [CGRect]?
                let counters = preview.type.profile
                let before = DispatchTime.now().uptimeNanoseconds
                if mode == .draft || mode == .draftDamage {
                    let point = try runner.center(.plan(.resize(i.isMultiple(of: 2) ? 5 : -5)))
                    preview.mouseDown(point)
                    let affected = preview.mouseUp(point)
                    if mode == .draftDamage { damage = affected }
                } else if preview.scene.paused {
                    preview.send(.replay)
                    preview.send(.tick)
                } else {
                    let regions = preview.advancePlayback(in: bitmap.size)
                    if mode == .adaptive { damage = regions }
                }
                let middle = DispatchTime.now().uptimeNanoseconds
                bitmap.draw(preview, damage: damage)
                let end = DispatchTime.now().uptimeNanoseconds
                if mode == .draft || mode == .draftDamage {
                    guard preview.shadow?.scene.phase == .proposed, let originalWidth,
                          let width = preview.shadow?.scene.rows.first?.proposed?.width,
                          i.isMultiple(of: 2) ? width > originalWidth : width == originalWidth else {
                        throw PreviewError("Shadow resize missed its selected draft member")
                    }
                } else {
                    guard preview.scene.inputs.delivered == i % 120 + 1 else { throw PreviewError("Lost editor input") }
                }
                guard measured, let start = counters, let sampled = preview.type.profile else { return }
                total.append(end - before)
                commit.append(middle - before)
                draw.append(end - middle)
                text.append(sampled.textNs - start.textNs)
                shape.append(sampled.shapeNs - start.shapeNs)
                if let damage {
                    partial += 1
                    // Damage rectangles may overlap. Report requested area,
                    // capped at the full canvas, separately from paint time.
                    var requested: CGFloat = 0
                    for rect in damage where rect.intersects(bounds) {
                        let clipped = rect.intersection(bounds)
                        requested += clipped.width * clipped.height
                    }
                    area += min(surface, requested)
                } else { area += surface }
            }
        }
        for i in 0..<warmups { try frame(i, measured: false) }
        preview.type.startProfile()
        let before = TaskSample.read()
        for i in 0..<count { try frame(i, measured: true) }
        let after = TaskSample.read()
        guard let values = preview.type.profile, total.count == count, values.textDraws > 0,
              mode != .adaptive || partial >= count * 3 / 4,
              mode != .draftDamage || partial == count else {
            throw PreviewError("Missing profile records or partial draws")
        }
        try emit(Work(
            workload: mode.rawValue, scale: scale, warmups: warmups, count: count,
            fullFrames: count - partial, partialFrames: partial,
            damagePPM: Int((area * 1_000_000 / (surface * CGFloat(count))).rounded()),
            textDraws: values.textDraws, shapedLines: values.shapedLines, cachedLines: preview.type.count,
            before: before, after: after, total: Distribution(total), reduce: Distribution(commit),
            draw: Distribution(draw), text: Distribution(text), shape: Distribution(shape), clockPair: Distribution(clock)))
    }
}
