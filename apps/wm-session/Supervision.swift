import BarSession
import Darwin
import Foundation
import Synchronization

package protocol Pausable: AnyObject {
    var pid: pid_t { get }
    var birth: UInt64 { get }
    func confirm() throws
    func pause() throws
    func checkRelease() throws
}

final class Migration: Pausable {
    let incumbent: Incumbent
    let initialMode: Mode
    var pid: pid_t { initialMode == .enabled ? incumbent.lifetime.pid : 0 }
    var birth: UInt64 { initialMode == .enabled ? incumbent.lifetime.birth : 0 }
    private var subscription: TrialChild?
    init(_ incumbent: Incumbent, mode: Mode) {
        self.incumbent = incumbent
        initialMode = mode
    }

    func confirm() throws { subscription = try incumbent.monitor(initialMode) }

    func pause() throws {
        guard let subscription, subscription.quiet else { throw TrialError.lost }
        if initialMode == .enabled {
            try incumbent.pause()
            guard try Mode.read(subscription.line(until: Clock.now + 1_000 * Clock.ms)) == .disabled else {
                throw TrialError.pauseFailed
            }
        }
        guard subscription.quiet, incumbent.lifetime.current else { throw TrialError.lost }
        subscription.stop()
        self.subscription = nil
        try incumbent.retire()
    }

    func checkRelease() throws { try IndependentStart.exclusive() }
}

final class Interrupts {
    let cancelled = Atomic<Bool>(false)
    private var sources = [any DispatchSourceSignal]()

    init() {
        for sig in [SIGINT, SIGTERM, SIGHUP, SIGQUIT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .global(qos: .userInitiated))
            source.setEventHandler { [weak self] in self?.cancelled.store(true, ordering: .releasing) }
            source.resume()
            sources.append(source)
        }
    }

    deinit {
        for source in sources { source.cancel() }
    }
}

// The guardian never runs the UI or waits on AX. Timed grants cannot
// be extended. A login grant remains bound to both processes and their locks.
package final class Guardian {
    private let interlock: Interlock
    private let incumbent: any Pausable
    private let worker: TrialChild
    private let fixture: TrialChild?
    private let heartbeatMS: UInt64
    private var hasReport = false

    package init(_ lock: Interlock, _ owner: any Pausable, _ worker: TrialChild, fixture: TrialChild? = nil,
                 heartbeatMS: UInt64 = 1_500) {
        interlock = lock
        incumbent = owner
        self.worker = worker
        self.fixture = fixture
        self.heartbeatMS = heartbeatMS
    }

    private func receive(_ deadline: UInt64) throws -> Progress {
        let event = try JSONDecoder().decode(Progress.self, from: worker.line(until: deadline))
        if case .failed(let reason) = event { hasReport = true; throw reason }
        if case .finished = event { hasReport = true }
        return event
    }

    private func watch(_ grant: Commission, expectedShortcuts: Int, end: UInt64, stop: () -> Bool,
                       report: (Progress) -> Void) throws {
        // Count awake time for the resident watchdog. A suspended machine
        // cannot emit heartbeats. An explicit timed grant still expires.
        func watchdogClock() -> UInt64 {
            grant.resident ? clock_gettime_nsec_np(CLOCK_UPTIME_RAW) : Clock.now
        }
        var next = watchdogClock() + 3 * Clock.second
        var active = false, steps = 0
        func finish(_ receipt: WriterReceipt) throws {
            report(.finished(receipt))
            if let issue = receipt.issue { throw issue }
            guard active, grant.kind != .proof || steps == ProofStep.allCases.count else {
                throw TrialError.unverified
            }
        }
        while Clock.now < end && !stop() {
            do { try interlock.ensure(.armed) }
            catch TrialError.cancelled { break }
            try incumbent.checkRelease()
            guard fixture?.pollExit() == nil else { throw TrialError.fixture }
            let awake = watchdogClock()
            guard awake < next else { throw TrialError.timeout }
            let by = min(end, Clock.now + (next - awake))
            if try !worker.waiting(Clock.wait(by, atMost: grant.resident ? 350 : 100)) { continue }
            // A terminal frame may straddle the timer boundary. Receiving a
            // receipt never extends the controller's independent write lease.
            let limit = Clock.now + 200 * Clock.ms
            let event = try receive(active && grant.kind == .desktop ? limit : min(end, limit))
            switch event {
            case .active(let routes):
                guard !active, routes == expectedShortcuts else { throw TrialError.shortcut }
                active = true
            case .verified(let step, _, _):
                guard active, grant.kind == .proof, ProofStep.allCases.indices.contains(steps),
                      ProofStep.allCases[steps] == step else { throw TrialError.unverified }
                steps += 1
            case .sample:
                guard active, grant.resident else { throw TrialError.channel }
            case .beat:
                guard active else { throw TrialError.channel }
            case .finished(let receipt): return try finish(receipt)
            default: throw TrialError.channel
            }
            next = watchdogClock() + heartbeatMS * Clock.ms
            report(event)
        }
        guard active, grant.kind == .desktop else { throw TrialError.timeout }
        // Both ends have a deadline. The worker can send its final receipt
        // and close before this send. Fence via the interlock first. EPIPE
        // alone neither disproves completion nor counts as a receipt.
        try interlock.requestStop()
        try? worker.send(Wire.encode(Direction.stop))
        let grace = Clock.now + Clock.second
        while Clock.now < grace {
            let event = try receive(grace)
            if case .finished(let receipt) = event { return try finish(receipt) }
            if case .sample = event, grant.resident { continue }
            guard event == .beat else { throw TrialError.channel }
        }
        throw TrialError.timeout
    }

    package func run(_ kind: TrialKind, seconds: Int, expectedShortcuts: Int, profileRevision: String? = nil,
                     resident: Bool = false, stop: () -> Bool = { false },
                     beforePause: () throws -> Void = {}, report: (Progress) -> Void = { _ in }) throws {
        let independent = incumbent.pid == 0 && incumbent.birth == 0
        let request = Commission(kind, "", seconds: seconds, fixture: fixture?.pid, resident: resident,
                                 independent: independent, profileRevision: profileRevision)
        guard request.valid, (1...64).contains(expectedShortcuts) else { throw TrialError.lease }
        let token = try interlock.prepare(pid: incumbent.pid, birth: incumbent.birth)
        let grant = Commission(kind, token, seconds: seconds, fixture: fixture?.pid, resident: resident,
                               independent: independent, profileRevision: profileRevision)
        let result: Result<Void, Error> = Result {
            try incumbent.confirm()
            try worker.send(Wire.encode(Direction.prepare(grant)))
            let ready = try receive(Clock.now + 5 * Clock.second)
            guard case .ready(let screens, let count) = ready, (1...2).contains(screens),
                  count > 0 || (independent && count == 0),
                  worker.quiet, !stop() else { throw TrialError.cancelled }
            report(ready)
            if let fixture {
                guard try fixture.line(until: Clock.now + Clock.second) == Data("ready".utf8), fixture.quiet else {
                    throw TrialError.fixture
                }
            }
            try beforePause()
            guard !stop(), worker.quiet else { throw TrialError.cancelled }
            try interlock.arm()
            let offNS = Clock.now
            let end = resident ? Commission.running : offNS + UInt64(seconds) * Clock.second
            try incumbent.pause()
            try interlock.ensure(.armed)
            guard !stop(), Clock.now < end else { throw TrialError.cancelled }
            if let fixture {
                try fixture.send(Data([1]))
                guard try fixture.line(until: min(end, Clock.now + 2 * Clock.second)) == Data("shown".utf8)
                else { throw TrialError.fixture }
            }
            try incumbent.checkRelease()
            try worker.send(Wire.encode(Direction.begin(until: end)))
            try watch(grant, expectedShortcuts: expectedShortcuts, end: end, stop: stop, report: report)
        }
        // A controlled, failed transaction has a report. A disappearing
        // process has none. Never turn a crash into an implicit restart.
        let alreadyExited = worker.pollExit() != nil
        if case .failure = result {
            try? interlock.requestStop()
            try? worker.send(Wire.encode(Direction.stop))
        }
        let code = worker.stop(graceMS: 600)
        let stage = fixture?.stop(graceMS: 400)
        try interlock.release()
        if !hasReport, !worker.killedForCleanup, !stop() {
            // The last callback can take us past the heartbeat deadline
            // even though the child already exited. Use waitpid evidence.
            if code & 0x7f != 0 || (code != 0 && (alreadyExited || isBrokenChannel(result))) {
                throw TrialError.writerCrash
            }
            if code == 0, alreadyExited || isBrokenChannel(result) { throw TrialError.channel }
        }
        try result.get()
        guard code == 0, stage == nil || stage == 0 else { throw TrialError.controller }
    }

    private func isBrokenChannel(_ result: Result<Void, Error>) -> Bool {
        if case .failure(TrialError.channel) = result { return true }
        return false
    }
}
