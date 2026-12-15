import Dispatch
import Foundation
import QuartzCore
import Synchronization

// Numeric only. No event, key, target, title, capture or application name is
// retained. AppKit coalesces draws, so an event-to-frame interval starts at
// the newest commit drawn. Count the superseded intervals separately.
package final class FrameTiming: Sendable {
    private struct Samples {
        var total = 0
        var recent = [UInt64]()

        mutating func record(_ ns: UInt64) {
            if recent.count < 512 { recent.append(ns) }
            else { recent[total % 512] = ns }
            total += 1
        }

        var summary: String {
            let ordered = recent.sorted()
            if ordered.isEmpty { return "n=0" }
            let times = [50, 95, 99, 100].map { rank in
                String(ordered[(ordered.count * rank + 99) / 100 - 1])
            }
            return "n=\(total) " + times.joined(separator: "/")
        }
    }

    private struct Ledger {
        var pending: (receipt: UInt64, commit: UInt64)?
        var drawn: (start: UInt64, end: UInt64, input: UInt64?)?
        var delivery = Samples(), commit = Samples(), wait = Samples()
        var drawing = Samples(), submission = Samples(), whole = Samples()
        var coalesced = 0, lost = 0, discarded = 0
        var resized = 0, hidden = 0, restored = 0
    }

    private let history = Mutex(Ledger())
    package init() {}
    static var now: UInt64 { DispatchTime.now().uptimeNanoseconds }

    package func committed(timestamp: Double, received: UInt64, at time: UInt64) {
        history.withLock { sample in
            let ns = timestamp * 1e9
            if ns.isFinite, ns > 0, ns < Double(UInt64.max), UInt64(ns) <= received {
                sample.delivery.record(received - UInt64(ns))
            }
            if sample.pending != nil { sample.coalesced += 1 }
            sample.commit.record(time - received)
            sample.pending = (received, time)
        }
    }

    package func drew(start: UInt64, end: UInt64) {
        history.withLock { sample in
            sample.drawing.record(end - start)
            if let input = sample.pending, input.commit <= start { sample.wait.record(start - input.commit) }
            if sample.drawn != nil { sample.lost += 1 }
            sample.drawn = (start, end, sample.pending?.receipt)
            sample.pending = nil
        }
    }

    package func submitted(at end: UInt64) {
        history.withLock { sample in
            guard let frame = sample.drawn, frame.end <= end else { return }
            sample.submission.record(end - frame.end)
            if let input = frame.input, input <= end { sample.whole.record(end - input) }
            sample.drawn = nil
        }
    }

    func resized() { history.withLock { $0.resized += 1 } }
    package func visibility(_ visible: Bool) {
        history.withLock { sample in
            if visible { sample.restored += 1 }
            else {
                sample.hidden += 1
                if sample.pending != nil { sample.discarded += 1 }
                if sample.drawn != nil { sample.lost += 1 }
                sample.pending = nil
                sample.drawn = nil
            }
        }
    }

    package var summary: String {
        let s = history.withLock { $0 }
        return """
        AppKit workbench, ns, most recent 512 per stage, p50/p95/p99/max
        NSEvent timestamp → receipt \(s.delivery.summary)
        Receipt → state commit \(s.commit.summary)
        State commit → draw \(s.wait.summary)
        Draw \(s.drawing.summary)
        Draw end → layer submission \(s.submission.summary)
        Receipt → layer submission \(s.whole.summary)
        Coalesced \(s.coalesced) · discarded \(s.discarded) · unmatched draws \(s.lost)
        Resizes \(s.resized) · hidden \(s.hidden) · restored \(s.restored)
        Physical input, compositor delivery and visible presentation unavailable.
        """
    }
}

// display() returning marks the AppKit root surface handing its content to
// the backing layer. It has no hardware-presented timestamp. A transaction
// completion would not supply that missing signal either.
final class WorkbenchLayer: CALayer {
    var timing: FrameTiming?
    override func display() {
        super.display()
        timing?.submitted(at: FrameTiming.now)
    }
}
