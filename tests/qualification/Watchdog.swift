import AeroSpaceReader
import Darwin
import DesktopCore
import Dispatch
import Foundation
import LocalSystem
import Observer
import Synchronization

// Child.worker executes this binary again. Exercise the production pipe, drain,
// process-group fence and waitpid without starting a vendor or reading the desktop.
func fixtureWorker() throws {
    guard getpgrp() == getpid() else { throw Reason.unauthorized }
    try PeerIdentity().check(STDIN_FILENO, expectedParent: getppid())
    let control = try Socket(STDIN_FILENO)
    let until = monotonic() + 8 * sec
    func frame(_ e: SourceEvent) throws -> Data {
        Frames.encode(try PropertyListEncoder().encode(e), kind: 2)
    }
    var subscribed = false
    var first = true
    var pollers = [watches(control.fd)]
    while monotonic() < until, try waitFor(&pollers, until: until) > 0 {
        guard let op = try control.read(upTo: 1)?.first else { continue }
        if op == 2 && !subscribed {
            subscribed = true
            try control.sendAll(frame(.connected), until: until)
            continue
        }
        guard op == 1 else { throw Reason.malformed }
        let t = monotonic()
        var sample = example(t)
        if !subscribed {
            // A real pair of frames on a single worker connection for OneShot.
            let pair = try frame(.invalidated) + frame(.observation(sample, ReadCost()))
            try control.sendAll(pair, until: until)
            return
        }
        if first {
            first = false
            sample.version = .value(String(getpid()), at: t)
            try control.sendAll(frame(.observation(sample, ReadCost())), until: until)
        } else {
            // A bounded stand-in for a CLI descendant. It inherits the worker's
            // private process group and cannot outlive a test by more than 6 s.
            var child = pid_t()
            let started = "/bin/sleep".withCString { path in
                "6".withCString { seconds in
                    var args: [UnsafeMutablePointer<CChar>?] = [
                        UnsafeMutablePointer(mutating: path), UnsafeMutablePointer(mutating: seconds), nil,
                    ]
                    return posix_spawn(&child, path, nil, nil, &args, nil)
                }
            }
            guard started == 0 && getpgid(child) == getpid() else { throw Reason.unavailable }
            usleep(1_540_000)
            sample.version = .value("late", at: t)
            try control.sendAll(frame(.observation(sample, ReadCost())), until: until)
            // Ignore half-close. The parent's real grace timeout must fence the group.
            sleep(4)
            return
        }
    }
}

// A process group can transiently return EPERM as a worker's descendants
// are reparented. Only ESRCH proves absence. Never retry an effect or send
// another signal to a potentially recycled group after reaping its leader.
private func confirmGroupExit(probe: () -> Int32, retry: () -> Bool) -> Bool {
    repeat {
        switch probe() {
        case ESRCH: return true
        case 0, EPERM, EINTR: break
        default: return false
        }
    } while retry()
    return false
}

func groupExitCases() throws {
    func confirm(_ samples: [Int32]) -> Bool {
        var cursor = samples.makeIterator()
        var remaining = samples.count
        return confirmGroupExit(probe: { cursor.next() ?? ESRCH }, retry: {
            remaining -= 1
            return remaining > 0
        })
    }
    try check(confirm([0, EPERM, EINTR, ESRCH]), "failed to observe the last exit")
    try check(!confirm([0, 0]) && !confirm([EPERM, EPERM]), "unconfirmed exit accepted")
    try check(!confirm([EINVAL, ESRCH]), "unexpected probe failure suppressed")
}

private final class Timeline: Sendable {
    struct Marks: Sendable {
        var started: Tick = 0, retiring: Tick = 0, drain: Tick = 0, reaped: Tick = 0
        var before: Tick = 0, cached: Tick = 0, answered: Tick = 0, cancelled: Tick = 0
        var drainingRead: Tick = 0, drainingAnswer: Tick = 0, stop: Tick = 0, closed: Tick = 0
        var replacement: Tick = 0
        var opened = 0, active = 0, peak = 0, reaps = 0, permissionRaces = 0
        var lateBuffered = false, lateAccepted = false, groupGone = false
        var error = ""
    }
    let marks = Mutex(Marks())
    let entered = DispatchSemaphore(value: 0)
    let draining = DispatchSemaphore(value: 0)
    let done = DispatchSemaphore(value: 0)
    let retry: Bool
    init(retry: Bool) { self.retry = retry }
}

private final class TimedPort: ObservationPort {
    let inner: AeroSpacePort
    let times: Timeline
    private var reads = 0
    private var leader: pid_t?
    var descriptor: Int32 { inner.descriptor }

    init(_ times: Timeline) throws {
        self.times = times
        times.marks.withLock {
            if $0.opened > 0 { $0.replacement = monotonic() }
            $0.opened += 1
            $0.active += 1
            $0.peak = max($0.peak, $0.active)
        }
        inner = try AeroSpacePort()
    }
    func subscribe() throws { try inner.subscribe() }
    func request() throws {
        reads += 1
        if reads == 2 { times.marks.withLock { $0.started = monotonic() } }
        try inner.request()
    }
    func receive() throws -> [SourceEvent] {
        let events = try inner.receive()
        for case .observation(let result, _) in events {
            if let v = result.version.value, let pid = pid_t(v), pid > 1, getpgid(pid) == pid {
                leader = pid
            } else {
                times.marks.withLock { $0.lateAccepted = true }
            }
        }
        return events
    }
    func stop() {
        if reads == 2 {
            times.marks.withLock { $0.retiring = monotonic() }
            if times.retry {
                times.entered.signal()
                // Keep cleanup outstanding beyond the maximum 480 ms first backoff.
                usleep(650_000)
                var byte: UInt8 = 0
                let n = recv(descriptor, &byte, 1, MSG_PEEK)
                times.marks.withLock { $0.lateBuffered = n == 1 }
            }
            times.marks.withLock { $0.drain = monotonic() }
            if times.retry { times.draining.signal() } else { times.entered.signal() }
        }
        inner.stop()
        let finished = monotonic()
        var gone = false, sawPermissionRace = false
        if let leader {
            var status: Int32 = 0
            let reaped = waitpid(leader, &status, WNOHANG) == -1 && errno == ECHILD
            let deadline = finished + 500 * ms
            gone = reaped && confirmGroupExit(probe: {
                let code = kill(-leader, 0) == 0 ? 0 : errno
                if code == EPERM { sawPermissionRace = true }
                return code
            }, retry: {
                guard monotonic() < deadline else { return false }
                usleep(1_000)
                return monotonic() < deadline
            })
        }
        times.marks.withLock {
            if sawPermissionRace { $0.permissionRaces += 1 }
            if reads == 2 {
                $0.reaped = finished
                $0.groupGone = gone
            }
            if gone { $0.reaps += 1 }
            $0.active -= 1
        }
    }
}

private func probe(_ token: UUID, _ control: SessionControl, _ times: Timeline) throws {
    let directory = try Directory(isolated: token)
    let client = Client(directory)
    func until(_ predicate: (Health) -> Bool) throws -> Reply {
        let end = monotonic() + 3 * sec
        repeat {
            let reply = try client.read(Request(.health))
            if let h = reply.health, predicate(h) { return reply }
            usleep(5_000)
        } while monotonic() < end
        throw Reason.timeout
    }
    func issue(_ action: Action) throws -> Socket {
        var request = Request(action)
        request.fresh = action != .watch
        let until = monotonic() + sec
        let s = try directory.connect(until: until)
        try s.sendAll(Frames.encode(Wire.encode(request)), until: until)
        return s
    }
    func terminal(_ s: Socket) throws -> Reply {
        let end = monotonic() + sec
        var pollers = [watches(s.fd)]
        var frames = Frames(limit: Wire.responseLimit + 1)
        while monotonic() < end, try waitFor(&pollers, until: end) > 0 {
            if let data = try s.read() { try frames.append(data) }
            if let bytes = try frames.pop() { return try JSONDecoder().decode(Reply.self, from: bytes) }
        }
        throw Reason.timeout
    }

    let seed = try until { $0.refreshes == 1 && $0.lastRefreshNs != nil }
    try check(seed.quality == .verified, "worker failed to seed")
    let watch = try issue(.watch)
    _ = try until { $0.watches == 1 }
    let fresh = try issue(.health)
    let before = try until { $0.slowReads == 1 && $0.waitingReservations == 1 }
    try check(before.refreshing == true && before.health?.sourceGaps == 0, "stall not in flight")
    let lead = times.marks.withLock { $0.started + 1_400 * ms }
    while monotonic() < lead { usleep(1_000) }
    let pre = try client.read(Request(.snapshot))
    times.marks.withLock { $0.before = monotonic() }
    try check(pre.quality == .stale && pre.refreshing == true, "no cached read before deadline")
    try check(times.entered.wait(timeout: .now() + 3) == .success, "no watchdog retirement")
    times.marks.withLock { $0.cached = monotonic() }
    let snapshot = try client.read(Request(.snapshot))
    times.marks.withLock { $0.answered = monotonic() }
    try check(
        snapshot.origin == .cached && snapshot.quality == .stale && snapshot.epoch == seed.epoch
            && snapshot.backendVersion == seed.backendVersion && snapshot.refreshing == false,
        "stale cache lost or late reply accepted")
    let failed = try terminal(fresh)
    try check(
        failed.health?.lastFailure == .timeout && failed.health?.sourceGaps == 1
            && (failed.health?.lastRefreshNs ?? 0) >= 1_500 * ms && failed.origin == .refreshed,
        "watchdog or fresh outcome missing")
    watch.closeNow()
    let cancelled = try until {
        $0.watches == 0 && $0.operations.cancelled == 1 && $0.waitingReservations == 0
    }
    times.marks.withLock { $0.cancelled = monotonic() }
    guard let retryAt = cancelled.health?.retryAtNs else { throw Failure.mismatch("missing retry") }
    let pending = try issue(.health)
    _ = try until { $0.waitingReservations == 1 }
    if times.retry {
        // Check during the period where a retry is due but the old child is alive.
        while monotonic() < retryAt + 30 * ms { usleep(1_000) }
        let held = try client.read(Request(.health))
        try check(
            held.epoch == seed.epoch && held.health?.attempts == 1 && held.health?.waitingReservations == 1
                && held.health?.lastFailure == .timeout,
            "provider relaunched before reap")
        try check(times.draining.wait(timeout: .now() + 1) == .success, "no native drain")
        times.marks.withLock { $0.drainingRead = monotonic() }
        let inside = try client.read(Request(.snapshot))
        times.marks.withLock { $0.drainingAnswer = monotonic() }
        try check(
            inside.quality == .stale && inside.backendVersion == seed.backendVersion
                && inside.epoch == seed.epoch, "late bytes reached cache")
        let replacement = try terminal(pending)
        try check(
            replacement.quality == .verified && replacement.epoch == 2
                && replacement.health?.attempts == 2 && replacement.health?.sourceGaps == 1
                && replacement.backendVersion != "late",
            "retry lost, accepted an old frame or reused provider epoch")
    } else {
        times.marks.withLock { $0.stop = monotonic() }
        control.stop()
        var set = [watches(pending.fd)]
        guard try waitFor(&set, until: monotonic() + sec) > 0 else { throw Reason.timeout }
        do {
            _ = try pending.read()
            throw Failure.mismatch("pending request survived stop")
        } catch Reason.disconnected {}
        times.marks.withLock { $0.closed = monotonic() }
        let collides = try directory.claim()
        try check(!collides, "election released during stop")
        try rejected("endpoint still accepts") {
            _ = try directory.connect(until: monotonic() + 25 * ms)
        }
    }
}

func watchdogCase(retry: Bool) throws {
    let token = UUID()
    let dir = try Directory(isolated: token)
    let login = dir.identity.login
    let path = "/private/tmp/halcyon.\(login.user).\(login.audit)." + token.uuidString.lowercased()
    guard try dir.claim() else { throw Reason.busy }
    defer { _ = rmdir(path) }
    let control = try SessionControl()
    let times = Timeline(retry: retry)
    let owner = ObservationSession(
        policy: try Profile.load(), control: control, makePort: { try TimedPort(times) })
    let h = try owner.run(in: dir) {
        DispatchQueue.global(qos: .userInitiated).async {
            defer {
                control.stop()
                times.done.signal()
            }
            do { try probe(token, control, times) } catch {
                times.marks.withLock { $0.error = String(describing: error) }
            }
        }
    }
    try check(times.done.wait(timeout: .now() + 2) == .success, "watchdog driver")
    try check(!FileManager.default.fileExists(atPath: path + "/observer"), "leaked session endpoint")
    let m = times.marks.withLock { $0 }
    try balanced(h.operations)
    try check(
        h.connections == 0 && h.leases == 0 && h.watches == 0 && h.waitingReservations == 0
            && h.bufferedBytes == 0,
        "leaked channels or reservations")
    let instants = [
        "before": m.before, "retiring": m.retiring, "drain": m.drain, "reaped": m.reaped,
        "cached": m.cached,
        "drainingRead": m.drainingRead, "drainingAnswer": m.drainingAnswer,
        "answered": m.answered, "cancelled": m.cancelled, "stop": m.stop, "closed": m.closed,
        "replacement": m.replacement,
    ].filter { $0.value != 0 }.mapValues { Int64($0) - Int64(m.started) }
    struct Summary: Encodable {
        let retry: Bool
        let relativeNs: [String: Int64]
        let opened, peak, reapedGroups, permissionRaces: Int
        let lateBuffered, lateAccepted: Bool
        let totals: Accounting
    }
    let report = Summary(
        retry: retry, relativeNs: instants, opened: m.opened, peak: m.peak, reapedGroups: m.reaps,
        permissionRaces: m.permissionRaces, lateBuffered: m.lateBuffered,
        lateAccepted: m.lateAccepted, totals: h.operations)
    print(String(decoding: try Wire.encode(report), as: UTF8.self))
    try check(m.error.isEmpty, m.error)
    // Keep teardown failures distinguishable even when the outer driver
    // captures stdout. Report only counts and flags, never process identities.
    try check(m.opened == (retry ? 2 : 1), "unexpected worker count \(m.opened)")
    try check(m.peak == 1, "overlapping workers, peak \(m.peak)")
    try check(m.active == 0, "remaining active workers \(m.active)")
    try check(!m.lateAccepted, "late or unidentifiable worker frame reached the reader")
    try check(m.groupGone, "stalled worker or descendant did not clear its process group")
    try check(m.reaps == m.opened, "verified \(m.reaps) reaps for \(m.opened) groups")
    try check(
        m.started < m.before && m.before < m.retiring && m.retiring <= m.cached && m.cached < m.answered
            && m.answered < m.cancelled && m.cancelled < m.reaped && m.drain + 90 * ms <= m.reaped,
        "cached reply and watch cancellation did not finish inside watchdog teardown")
    if retry {
        try check(
            m.lateBuffered && m.replacement >= m.reaped && m.drain > m.retiring + 480 * ms
                && m.drain <= m.drainingRead && m.drainingRead < m.drainingAnswer
                && m.drainingAnswer < m.reaped,
            "no late frame, early replacement or insufficient overlap")
    } else {
        try check(
            m.drain <= m.cached && m.cancelled <= m.stop && m.stop < m.closed && m.closed < m.reaped
                && h.operations.cancelled == 2, "pending request was not cancelled during stop")
    }
}
