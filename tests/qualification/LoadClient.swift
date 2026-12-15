import Darwin
import DesktopCore
import Foundation
import LocalSystem
import Observer

private func signalParent(_ text: String) throws {
    try FileHandle.standardOutput.write(contentsOf: Data((text + "\n").utf8))
}

private struct Burst: Encodable {
    var attempts = 0, rejected = 0, failed = 0
    var elapsed: [Tick] = []
    var late: [Tick] = []
    var scheduled: [Tick] = []
    var admit: [Tick] = []
    var queued: [Tick] = []
    var auth: [Tick] = []
    var projection: [Tick] = []
    var errors: [String: Int] = [:]
}

private struct Tap: Encodable {
    var changes = 0, gaps = 0, seeds = 0
    var publication: [Tick] = []
}

// Only a new subscription with an explicit pre-admission busy result may retry.
// All attempts remain in the host totals. A disconnect after admission is terminal.
private func subscribe(_ request: Request, via directory: Directory, receive: (Reply) throws -> Void)
    throws
{
    enum Setup: Error { case denied }
    for attempt in 0...3 {
        var issued = false
        do {
            try Client.run(request, via: directory) { reply in
                if !issued && reply.error == .busy { throw Setup.denied }
                issued = true
                try receive(reply)
            }
            return
        } catch Setup.denied {
            guard attempt < 3 else { throw Reason.busy }
            usleep(useconds_t(2000 << attempt))
        }
    }
    throw Reason.busy
}

// Same process identity for a series of connections. Decisions are made per connection.
func loadClient(_ args: [String], via directory: Directory) throws {
    guard let amount = Int(args[2]), (1...5000).contains(amount) else { throw Reason.protocolError }
    switch args[0] {
    case "tap":
        var r = Request(.watch)
        r.seconds = amount
        r.limit = 1000
        var tap = Tap()
        try subscribe(r, via: directory) { reply in
            guard let event = reply.event else { throw reply.error ?? Reason.protocolError }
            switch event {
            case .gap: tap.gaps += 1
            case .seed:
                tap.seeds += 1
                if tap.seeds == 1 { try signalParent("ready") }
            case .change:
                tap.changes += 1
                if let start = reply.publishedNs { tap.publication.append(monotonic() - start) }
            case .end: break
            }
        }
        try signalParent(String(decoding: Wire.encode(tap), as: UTF8.self))
    case "burst", "reuse":
        let action = args.count == 4 ? Action(rawValue: args[3]) : .snapshot
        guard let action, action != .watch else { throw Reason.unsupported }
        let lease = args[0] == "reuse" ? Client(directory) : nil
        func once(_ consume: (Reply) throws -> Void) throws {
            let request = Request(action)
            if let lease {
                try consume(lease.read(request))
            } else {
                try Client.run(request, via: directory, receive: consume)
            }
        }
        try once { _ in }
        try signalParent("ready")
        let fields = readLine()?.split(separator: " ") ?? []
        guard fields.first == "go" else { throw Reason.interrupted }
        let initial = fields.count == 3 ? Tick(fields[1]) ?? 0 : 0
        let period = fields.count == 3 ? Tick(fields[2]) ?? 0 : 0
        var timebase = mach_timebase_info_data_t()
        guard mach_timebase_info(&timebase) == KERN_SUCCESS else { throw Reason.unavailable }
        var burst = Burst()
        for index in 0..<amount {
            let target = initial + Tick(index) * period
            if period > 0 {
                while true {
                    let now = monotonic()
                    if now >= target { break }
                    let nanos = min(target - now, sec)
                    let ticks = nanos * UInt64(timebase.denom) / UInt64(timebase.numer)
                    _ = mach_wait_until(mach_absolute_time() + ticks)
                }
                burst.late.append(monotonic() - target)
            }
            burst.attempts += 1
            do {
                try autoreleasepool {
                    try once { reply in
                        if reply.error == .busy {
                            burst.rejected += 1
                            return
                        }
                        if let error = reply.error { throw error }
                        burst.elapsed.append(reply.clientNs!)
                        if period > 0 { burst.scheduled.append(monotonic() - target) }
                        burst.admit.append(reply.admittedNs!)
                        burst.queued.append(reply.queuedNs!)
                        if let auth = reply.authNs { burst.auth.append(auth) }
                        burst.projection.append(reply.servedNs!)
                    }
                }
            } catch {
                burst.failed += 1
                burst.errors[(error as? Reason)?.rawValue ?? "unknown", default: 0] += 1
            }
        }
        try signalParent(String(decoding: Wire.encode(burst), as: UTF8.self))
    case "churn":
        for _ in 0..<amount {
            guard readLine() == "go" else { throw Reason.interrupted }
            var r = Request(.watch)
            r.seconds = 30
            r.limit = 1000
            r.after = "\(UUID().uuidString.lowercased())/1"
            var gap = false
            var seeded = false
            do {
                try subscribe(r, via: directory) { reply in
                    guard let event = reply.event else { throw reply.error ?? Reason.protocolError }
                    switch event {
                    case .gap: gap = true
                    case .seed:
                        guard gap else { throw Reason.protocolError }
                        if !seeded {
                            try signalParent("seed")
                            seeded = true
                        }
                    default: break
                    }
                }
                throw Failure.mismatch("expected connection revocation")
            } catch Reason.disconnected {
                guard gap && seeded else { throw Reason.protocolError }
                try signalParent("closed")
            }
        }
    default: throw Reason.unsupported
    }
}
