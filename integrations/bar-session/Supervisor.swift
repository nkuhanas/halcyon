import BarChild
import Darwin
import Foundation

package final class Supervisor {
    package enum Observation {
        case health(Health)
        case previousLease
        case exitFailure, fatalSignal, externalSignal, forcedCleanup
    }

    private let files: SessionFiles
    private var lease: Lease
    private var child: pid_t = 0
    private var channel: Int32 = -1
    private let unresponsive: UInt64
    private var notified = false
    private static var uptime: UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

    package init(files: SessionFiles, lease: Lease,
                 unresponsive: UInt64 = 9_000_000_000) {
        self.files = files
        self.lease = lease
        self.unresponsive = unresponsive
    }

    // Called by the panel on unexpected EOF, or by the owner's stop command
    // if there is no longer a supervisor. Never release a subsequent lease.
    package static func recover(_ id: UUID, files: SessionFiles) throws {
        try files.claim()
        guard let record = try files.lease(), record.id == id else { return }
        guard record.mode != nil else { throw SessionError.incompatible }
        try files.clear(id)
    }

    private func publish(_ phase: Lease.Phase) throws {
        lease.phase = phase
        lease.checked = BarChild.now
        let usage = Usage.sample()
        lease.supervisorCPUUS = usage.cpu
        lease.supervisorBytes = usage.footprint
        lease.supervisorChildCPUUS = usage.childCPU
        lease.supervisorInterruptWakeups = usage.interrupts
        try files.publish(lease)
    }

    package func run(executable: String, arguments: [String],
                     observe: (Observation) -> Void = { _ in }, ready: () throws -> Void) throws {
        try files.claim()
        // A launchd restart can follow a hard kill of both processes.
        // The exclusive lock proves no other supervisor is publishing.
        if let orphan = try files.lease() {
            guard orphan.mode != nil else { throw SessionError.incompatible }
            try files.clear(orphan.id)
            observe(.previousLease)
        }
        try publish(.preparing)
        let result: Result<Void, Error> = Result {
            let (host, peer) = try Channel.pair()
            channel = host
            do {
                defer { close(peer) }
                child = try BarChild.launch(executable, arguments, input: peer, output: peer)
            }
            try watch(ready, observe: observe)
        }
        // Finish reaping the panel before relinquishing ownership.
        if let termination = reap() { observe(termination) }
        try files.clear(lease.id)
        try result.get()
    }

    private func watch(_ ready: () throws -> Void, observe: (Observation) -> Void) throws {
        var reader = Channel.Reader()
        var last = Self.uptime
        var lastCheck = last
        while true {
            if try files.stopping(lease.id) || lease.expired(BarChild.now) { return }
            let now = Self.uptime
            if now - last >= unresponsive { throw notified ? SessionError.timeout : SessionError.notReady }
            if notified && now - lastCheck >= 10_000_000_000 {
                lastCheck = now
                try publish(.active)
            }
            guard try Channel.available(channel, milliseconds: 750) else { continue }
            for event in try reader.receive(channel) {
                switch (lease.phase, event.kind) {
                case (_, .leave): return
                case (_, .failed): throw SessionError.notReady
                case (.preparing, .ready):
                    guard (1...64).contains(event.health.panels) else { throw SessionError.notReady }
                    guard try !files.stopping(lease.id), !lease.expired(BarChild.now) else { return }
                    try publish(.switching)
                    try Channel.send(Data([Instruction.present.rawValue]), to: channel)
                case (.switching, .painted), (.active, .painted):
                    guard event.health.panels > 0, event.health.draws > 0, !event.health.ownsFocus,
                          event.health.confirmed == event.health.panels || (notified && event.health.sleeping)
                    else { throw SessionError.failed }
                    lease.health = event.health
                    observe(.health(event.health))
                    if !notified {
                        try publish(.active)
                        try ready()
                        notified = true
                    }
                default: throw SessionError.transport
                }
                last = Self.uptime
            }
        }
    }

    private static func classify(_ status: Int32) -> Observation? {
        switch status & 0x7f {
        case 0: return status == 0 ? nil : .exitFailure
        case SIGSEGV, SIGILL, SIGABRT, SIGBUS, SIGFPE, SIGTRAP: return .fatalSignal
        default: return .externalSignal
        }
    }

    private func reap() -> Observation? {
        if channel >= 0 {
            try? Channel.send(Data([Instruction.quit.rawValue]), to: channel)
            close(channel)
            channel = -1
        }
        guard child > 1 else { return nil }
        var status: Int32 = 0
        let deadline = Self.uptime + 750_000_000
        repeat {
            let result = waitpid(child, &status, WNOHANG)
            if result == child { return Self.classify(status) }
            if result < 0 && errno == ECHILD { return nil }
            usleep(10_000)
        } while Self.uptime < deadline
        // Still our own unreaped panel process. No lookup by executable name.
        let state = waitpid(child, &status, WNOHANG)
        if state == child { return Self.classify(status) }
        if state == 0 {
            kill(child, SIGKILL)
            while waitpid(child, &status, 0) < 0 && errno == EINTR {}
            return .forcedCleanup
        }
        return nil
    }
}
