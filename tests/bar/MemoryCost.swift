import AppKit
import BarMemory
import BarSession
import Foundation

extension Checks {
    // No window, process enumeration, environment read, mouse event or
    // termination ticket. Exercise the real data source and AppKit drawing.
    static func memoryWorkload() throws {
        let app = NSApplication.shared
        guard app.activationPolicy() != .regular || app.setActivationPolicy(.accessory) else {
            throw Failure("offscreen policy")
        }
        let frames = (0..<4).map { change in
            Footprints((0..<600).map { i in
                let mib = (610 - i) * 2 + (i % 80 == 2 ? change * 7 : 0)
                return MemoryRow(id: .init(pid: pid_t(i + 200), birth: 5, owner: 1, name: "Example \(i)"),
                                 footprint: UInt64(mib) << 20, controllable: i % 11 != 5)
            })
        }
        var samples: [[UInt64]] = [[], [], []]
        var peak: UInt64 = 0, warm: UInt64 = 0
        let start = Usage.sample()
        let runs = 10
        weak var previous: MemoryCard?
        for run in 0..<runs {
            try autoreleasepool {
                let card = MemoryCard(size: CGSize(width: 446, height: 584), close: {})
                previous = card
                guard let scroll = card.subviews.compactMap({ $0 as? NSScrollView }).first,
                      let table = scroll.documentView as? NSTableView,
                      let bitmap = card.bitmapImageRepForCachingDisplay(in: card.bounds)
                else { throw Failure("panel structure") }
                card.present(frames[0])
                card.layoutSubtreeIfNeeded()
                for i in 0..<36 {
                    try autoreleasepool {
                        let page = (i / 3) * 50
                        let t = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
                        switch i % 3 {
                        case 0: table.scrollRowToVisible(page)
                        default: card.present(frames[(1 + i / 3) % 4])
                        }
                        card.layoutSubtreeIfNeeded()
                        card.cacheDisplay(in: card.bounds, to: bitmap)
                        samples[i % 3].append((clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t) / 1000)
                        let visible = table.rows(in: table.visibleRect)
                        try expect(table.numberOfRows == 600 && visible.length >= 8 &&
                                   NSLocationInRange(page, visible), "scroll lost the target row")
                        peak = max(peak, Usage.sample().footprint)
                    }
                }
                card.stop()
                try expect(table.numberOfRows == 0, "dismissal retained rows")
            }
            // Allow AppKit and Core Animation to release deferred work
            // just as they would between separate panel sessions.
            autoreleasepool {
                CATransaction.flush()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            }
            try expect(previous == nil, "dismissal retained the memory panel")
            if run == 1 { warm = Usage.sample().footprint }
        }
        let final = Usage.sample()
        try expect(app.windows.allSatisfy { !$0.isVisible }, "visible panel")
        var result: [String: UInt64] = [
            "panels": UInt64(runs), "rows": 600, "each": UInt64(samples[0].count),
            "peakBytes": peak, "warmBytes": warm, "endBytes": final.footprint,
            "totalCPUUS": final.cpu - start.cpu
        ]
        for (i, verb) in ["scroll", "change", "repeat"].enumerated() {
            let values = samples[i].sorted()
            for p in [50, 95, 99, 100] {
                result["\(verb)P\(p)US"] = values[(values.count * p - 1) / 100]
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        print(String(decoding: try encoder.encode(result), as: UTF8.self))
    }
}
