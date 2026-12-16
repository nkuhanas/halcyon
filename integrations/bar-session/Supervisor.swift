import BarChild
import BarTrial
import Darwin
import Foundation

package protocol Predecessor {
    func preflight() throws
    func withOriginalMeters(_ body: () throws -> Void) throws
    func begin(_ claim: () throws -> Void) throws
    func retained() throws -> Bool
    func restore() throws
}

extension Presentation: Predecessor {
    package func preflight() throws {
        guard try read().original else { throw SessionError.incompatible }
    }
    package func retained() throws -> Bool { try read().handedOff }
}

package final class Supervisor {
    private let files: SessionFiles
    private let previous: any Predecessor
    private var lease: Lease
    private var child: pid_t = 0
    private var channel: Int32 = -1
    private let unresponsive: UInt64
    private var notified = false
    private static var uptime: UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

    package init(files: SessionFiles, previous: any Predecessor, lease: Lease,
                 unresponsive: UInt64 = 9_000_000_000) {
        self.files = files
        self.previous = previous
        self.lease = lease
        self.unresponsive = unresponsive
    }

    // Called by the panel on unexpected EOF, or by the owner's stop command
    // if there is no longer a supervisor. Never release a subsequent lease.
    package static func recover(_ id: UUID, files: SessionFiles, previous: any Predecessor) throws {
        try files.claim()
        guard let record = try files.lease(), record.id == id else { return }
        if record.phase != .preparing { try previous.restore() }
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

    package func run(executable: String, arguments: [String], ready: () throws -> Void) throws {
        try files.claim()
        guard try files.lease() == nil else { throw SessionError.recovery }
        try previous.preflight()
        try publish(.preparing)
        let result: Result<Void, Error> = Result {
            let (host, peer) = try Channel.pair()
            channel = host
            do {
                defer { close(peer) }
                child = try BarChild.launch(executable, arguments, input: peer, output: peer)
            }
            try watch(ready)
        }
        // Whether activation, presentation, the GUI process, or an owner
        // stop failed, retire all native hit targets before handing back.
        reap()
        if lease.phase != .preparing {
            try? publish(.restoring)
            var restored = false
            for attempt in 0..<3 {
                if attempt > 0 { usleep(100_000) }
                do { try previous.restore(); restored = true; break } catch { continue }
            }
            guard restored else { throw SessionError.recovery }
        }
        try files.clear(lease.id)
        try result.get()
    }

    private func watch(_ ready: () throws -> Void) throws {
        var reader = Channel.Reader()
        var last = Self.uptime
        var lastCheck = last
        var misses = 0
        while true {
            if try files.stopping(lease.id) || lease.expired(BarChild.now) { return }
            let now = Self.uptime
            if now - last >= unresponsive { throw notified ? SessionError.timeout : SessionError.notReady }
            if notified && now - lastCheck >= 10_000_000_000 {
                lastCheck = now
                // If the owner reloads the original bar, yield. Never hide
                // the replacement or relaunch a process to fight the owner.
                do {
                    if try !previous.retained() { return }
                    misses = 0
                } catch {
                    misses += 1
                    if misses >= 2 { throw SessionError.failed }
                }
                try publish(.active)
            }
            guard try Channel.available(channel, milliseconds: 750) else { continue }
            for event in try reader.receive(channel) {
                switch (lease.phase, event.kind) {
                case (_, .leave): return
                case (_, .failed): throw SessionError.notReady
                case (.preparing, .ready):
                    guard (1...64).contains(event.health.panels) else { throw SessionError.notReady }
                    try previous.withOriginalMeters {
                        guard try !files.stopping(lease.id), !lease.expired(BarChild.now) else { return }
                        try previous.begin { try self.publish(.switching) }
                    }
                    guard lease.phase == .switching else { return }
                    try Channel.send(Data([Instruction.present.rawValue]), to: channel)
                case (.switching, .painted), (.active, .painted):
                    guard event.health.panels > 0, event.health.draws > 0,
                          event.health.confirmed == event.health.panels || (notified && event.health.sleeping)
                    else { throw SessionError.failed }
                    lease.health = event.health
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

    private func reap() {
        if channel >= 0 {
            try? Channel.send(Data([Instruction.quit.rawValue]), to: channel)
            close(channel)
            channel = -1
        }
        guard child > 1 else { return }
        var status: Int32 = 0
        let deadline = Self.uptime + 750_000_000
        repeat {
            let result = waitpid(child, &status, WNOHANG)
            if result == child || (result < 0 && errno == ECHILD) { return }
            usleep(10_000)
        } while Self.uptime < deadline
        // Still our own unreaped panel process. No lookup by executable name.
        if waitpid(child, &status, WNOHANG) == 0 {
            kill(child, SIGKILL)
            while waitpid(child, &status, 0) < 0 && errno == EINTR {}
        }
    }
}
