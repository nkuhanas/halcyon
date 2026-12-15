import Foundation

private struct Ring {
    var buffer: [Signal]
    var head = 0, size = 0, dropped = 0
    init(_ capacity: Int) { buffer = .init(repeating: Signal(), count: capacity) }
    mutating func push(_ s: Signal) {
        guard size < buffer.count else {
            dropped += 1
            return
        }
        buffer[(head + size) % buffer.count] = s
        size += 1
    }
    mutating func pop() -> Signal {
        let x = buffer[head]
        head = (head + 1) % buffer.count
        size -= 1
        return x
    }
}

private final class Inbox {
    let cv = NSCondition()
    var priority = Ring(32), normal = Ring(224)
    var done = 0, high = 0, streak = 0
    func put(_ s: Signal) {
        cv.lock()
        if s.source == 3 { done += 1 } else if s.source == 2 { priority.push(s) } else { normal.push(s) }
        high = max(high, normal.size + priority.size)
        cv.signal()
        cv.unlock()
    }
    func next() -> Signal? {
        cv.lock()
        defer { cv.unlock() }
        while normal.size + priority.size == 0 && done < 3 { cv.wait() }
        if priority.size > 0 && (streak < 8 || normal.size == 0) {
            streak += 1
            return priority.pop()
        }
        if normal.size > 0 {
            streak = 0
            return normal.pop()
        }
        return nil
    }
}

// C invokes this on foreign threads. A closure inside @main would inherit MainActor.
private nonisolated func receiveSignal(_ opaque: UnsafeMutableRawPointer?, _ s: Signal) {
    Unmanaged<Inbox>.fromOpaque(opaque!).takeUnretainedValue().put(s)
}

@main struct Events {
    static func main() {
        let scale = Scale.tiers[Int(CommandLine.arguments[1])!]
        let flood = CommandLine.arguments[2] == "flood"
        let maximum = flood ? 60000 : scale.rate * 2
        let inbox = Inbox()
        var graph = Graph(scale)
        var lag = [UInt64]()
        var actions = [UInt64]()
        var cached = [UInt64]()
        for _ in 0..<256 { _ = graph.lookup(1) }
        lag.reserveCapacity(maximum)
        actions.reserveCapacity(maximum / 5)
        cached.reserveCapacity(maximum / 5)
        var latest = Array(repeating: UInt64(0), count: scale.agents)
        var slow = Array(repeating: UInt64(0), count: 8)
        var held = 0
        var gaps = 0
        var resumed = 0
        var invalid = 0
        var cancelled = 0
        var denied = 0
        var epoch = 1
        var served = 0
        var h: UInt64 = 0
        if CommandLine.arguments[2] == "idle" {
            // No provider or timer activity between boundaries.
            let until = Date(timeIntervalSinceNow: 12)
            inbox.cv.lock()
            bench_begin("idle", 1)
            let t = now_ns()
            while inbox.cv.wait(until: until) {}
            bench_sample(now_ns() - t)
            bench_end(graph.lookup(0), 1, 0, 0, 0)
            inbox.cv.unlock()
            return
        }
        let ctx = Unmanaged.passUnretained(inbox).toOpaque()
        bench_begin(flood ? "flood" : "paced", maximum)
        let total = feed_start(
            ctx, receiveSignal, Int32(scale.rate), flood ? 1 : 0)
        precondition(total == maximum)
        while let s = inbox.next() {
            let i = Int(s.tick)
            let next = i < 3 * maximum / 4 || i % 127 == 1 || i == maximum - 2 ? 1 : 2
            epoch = max(epoch, next)
            if next < epoch {
                invalid += 1
            } else if s.source == 2 {
                let stale = feed_stale() != 0
                let status = graph.admit(i / 5)
                if status == 3 { cancelled += 1 }
                if status != 4 { denied += 1 }
                let reply = mix(status | (stale ? 1 << 32 : 0), graph.lookup(i / 5))
                h = mix(h, reply)
                let elapsed = now_ns() - s.at
                actions.append(elapsed)
                if stale { cached.append(elapsed) }
            } else {
                let j = graph.reduce(i)
                let v = UInt64(graph.rows[j].value)
                // One blocked client. At overflow invalidate the delta chain, then resume from a snapshot.
                if held == 8 {
                    held = 0
                    gaps += 1
                }
                slow[held] = v
                held += 1
                if served % 64 == 63 {
                    latest[0] = slow[held - 1]
                    if gaps > 0 { resumed += 1 }
                    held = 0
                }
                for k in 1..<scale.agents { latest[k] = v ^ UInt64(k) }
                h = mix(h, latest[i % scale.agents])
            }
            let end = now_ns()
            served += 1
            bench_sample(end - s.at)
            lag.append(end >= s.due ? end - s.due : 0)
        }
        feed_join()
        let dropped = inbox.normal.dropped + inbox.priority.dropped
        precondition(served + dropped == maximum && inbox.high <= 256 && !actions.isEmpty)
        latest.withUnsafeBytes { consume($0.baseAddress, $0.count) }
        bench_end(h, UInt64(served), Int32(inbox.high), Int32(dropped), Int32(denied + invalid))
        bench_aux("intent", &actions, actions.count)
        bench_aux("scheduled", &lag, lag.count)
        if !cached.isEmpty { bench_aux("duringStall", &cached, cached.count) }
        feed_stats(
            Int32(invalid), Int32(cached.count), Int32(gaps), Int32(resumed), Int32(inbox.normal.dropped),
            Int32(cancelled))
    }
}
