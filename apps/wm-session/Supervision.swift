import BarSession
import Darwin
import Foundation
import Synchronization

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

// The guardian never runs the UI or waits on AX. A login grant remains
// bound to both processes and their locks.
package final class Guardian {
    private let interlock: Interlock
    private let worker: TrialChild
    private let heartbeatMS: UInt64
    private var hasReport = false

    package init(_ lock: Interlock, _ worker: TrialChild, heartbeatMS: UInt64 = 1_500) {
        interlock = lock
        self.worker = worker
        self.heartbeatMS = heartbeatMS
    }

    private func receive(_ deadline: UInt64) throws -> Progress {
        let event = try JSONDecoder().decode(Progress.self, from: worker.line(until: deadline))
        if case .failed(let reason) = event { hasReport = true; throw reason }
        if case .finished = event { hasReport = true }
        return event
    }

    private func watch(expectedShortcuts: Int, stop: () -> Bool, report: (Progress) -> Void) throws {
        // Count awake time for the watchdog. A suspended machine cannot
        // emit heartbeats.
        func watchdogClock() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
        var next = watchdogClock() + 3 * Clock.second
        var active = false
        func finish(_ receipt: WriterReceipt) throws {
            report(.finished(receipt))
            if let issue = receipt.issue { throw issue }
            guard active else { throw TrialError.unverified }
        }
        while !stop() {
            do { try interlock.ensure(.armed) }
            catch TrialError.cancelled { break }
            let awake = watchdogClock()
            guard awake < next else { throw TrialError.timeout }
            if try !worker.waiting(Clock.wait(Clock.now + (next - awake), atMost: 350)) { continue }
            let event = try receive(Clock.now + 200 * Clock.ms)
            switch event {
            case .active(let routes):
                guard !active, routes == expectedShortcuts else { throw TrialError.shortcut }
                active = true
            case .sample, .beat:
                guard active else { throw TrialError.channel }
            case .finished(let receipt): return try finish(receipt)
            default: throw TrialError.channel
            }
            next = watchdogClock() + heartbeatMS * Clock.ms
            report(event)
        }
        guard active else { throw TrialError.timeout }
        // The worker can send its final receipt and close before this send.
        // Fence via the interlock first. EPIPE alone neither disproves
        // completion nor counts as a receipt.
        try interlock.requestStop()
        try? worker.send(Wire.encode(Direction.stop))
        let grace = Clock.now + Clock.second
        while Clock.now < grace {
            let event = try receive(grace)
            if case .finished(let receipt) = event { return try finish(receipt) }
            if case .sample = event { continue }
            guard event == .beat else { throw TrialError.channel }
        }
        throw TrialError.timeout
    }

    package func run(expectedShortcuts: Int, profileRevision: String? = nil, stop: () -> Bool = { false },
                     report: (Progress) -> Void = { _ in }) throws {
        guard (1...64).contains(expectedShortcuts) else { throw TrialError.lease }
        let grant = Commission(try interlock.prepare(), profileRevision: profileRevision)
        let result: Result<Void, Error> = Result {
            try worker.send(Wire.encode(Direction.prepare(grant)))
            let ready = try receive(Clock.now + 5 * Clock.second)
            guard case .ready(let screens) = ready, (1...2).contains(screens),
                  worker.quiet, !stop() else { throw TrialError.cancelled }
            report(ready)
            try interlock.arm()
            guard !stop() else { throw TrialError.cancelled }
            try worker.send(Wire.encode(Direction.begin))
            try watch(expectedShortcuts: expectedShortcuts, stop: stop, report: report)
        }
        // A controlled, failed transaction has a report. A disappearing
        // process has none. Never turn a crash into an implicit restart.
        let alreadyExited = worker.pollExit() != nil
        if case .failure = result {
            try? interlock.requestStop()
            try? worker.send(Wire.encode(Direction.stop))
        }
        let code = worker.stop(graceMS: 600)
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
        guard code == 0 else { throw TrialError.controller }
    }

    private func isBrokenChannel(_ result: Result<Void, Error>) -> Bool {
        if case .failure(TrialError.channel) = result { return true }
        return false
    }
}
