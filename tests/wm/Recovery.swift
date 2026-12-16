import Darwin
import Foundation
import WindowSession

private final class FakeOwner: Pausable {
    var pid: pid_t { fault == "independent" ? 0 : getpid() }
    var birth: UInt64 { fault == "independent" ? 0 : 12 }
    let actor: TrialChild
    let fault: String
    var outcome = ""
    var reaps = false

    init(_ actor: TrialChild, _ fault: String) {
        self.actor = actor
        self.fault = fault
    }
    func confirm() throws {
        outcome += "C"
        if fault == "absent" { throw TrialError.disabled }
    }
    func pause() throws {
        outcome += "P"
        if fault == "uncertain" { throw TrialError.pauseFailed }
    }
    func checkRelease() throws {
        if fault == "changed" { throw TrialError.lost }
    }
    func resume() throws {
        reaps = actor.pollExit() != nil
        var status: Int32 = 0
        check(waitpid(actor.pid, &status, WNOHANG) == -1 && errno == ECHILD)
        outcome += "R"
        if fault == "failedReturn" { throw TrialError.restoreFailed }
    }
}

func peer(_ fault: String, _ path: String) throws {
    signal(SIGPIPE, SIG_IGN)
    let base = open(path, O_DIRECTORY | O_NOFOLLOW | O_RDONLY)
    guard base >= 0 else { exit(72) }
    defer { close(base) }
    let lock = try Interlock(directory: base)
    let end = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) + 5_000_000_000
    guard case .prepare(let grant) = try Wire.next(until: end) else { exit(73) }
    try lock.enter(grant.session)
    if fault == "malformed" {
        _ = write(STDOUT_FILENO, "!\n", 2)
        exit(1)
    }
    try Wire.report(.ready(screens: 2, joined: grant.independent ? 0 : 8))
    guard case .begin(let until) = try Wire.next(until: end),
          grant.accepts(until, now: clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) else { exit(74) }
    if grant.resident {
        check(grant.independent == (fault == "independent") && until == Commission.running)
    }
    try lock.ensure(.armed)
    if fault == "died" { exit(75) }
    if fault == "registration" {
        try Wire.report(.active(shortcuts: 55))
        exit(76)
    }
    try Wire.report(.active(shortcuts: 56))
    if fault == "noReceipt" { exit(0) }
    if fault == "stall" { while true { usleep(50_000) } }
    if grant.resident {
        try Wire.report(.sample(WriterReceipt(writes: 0, frames: 1)))
        try Wire.report(.beat)
    }
    if grant.resident || fault == "stopped" || fault == "expiry" || fault == "cleanup" {
        guard case .stop = try Wire.next(until: end) else { exit(77) }
    }
    if fault == "partial" {
        try Wire.report(.verified(.tile, changed: 1, microseconds: 12))
    }
    let terminal = WriterReceipt(writes: 2, frames: 2, stream: true, interrupted: fault == "interrupted",
                                 cleanup: fault == "cleanup" ? failedCleanup() : ReturnReport())
    try Wire.report(.finished(terminal))
}

func checkRecovery() throws {
    check(try Mode.read(Data(#"{"_event":"mode-changed"}"#.utf8)) == .disabled)
    check(try Mode.read(Data(#"{"_event":"mode-changed","mode":"main"}"#.utf8)) == .enabled)
    for s in ["", "{}", #"{"_event":"mode-changed","mode":null}"#, #"{"_event":"mode-changed","mode":"other"}"#,
              #"{"_event":"mode-changed","_event":"mode-changed"}"#] {
        refuses { _ = try Mode.read(Data(s.utf8)) }
    }
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: tmp) }
    let base = open(tmp.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    check(base >= 0)
    defer { close(base) }
    let exe = Bundle.main.executableURL!.resolvingSymlinksInPath().path
    // Each row launches a real, unprivileged, headless peer. No incumbent,
    // accessibility APIs or global session files in the qualification graph.
    for fault in ["normal", "stopped", "absent", "preflight", "uncertain", "died", "registration", "changed",
                  "malformed", "stall", "partial", "failedReturn", "expiry", "simultaneous", "noReceipt",
                  "interrupted", "cleanup", "resident", "independent"] {
        let lock = try Interlock(directory: base)
        let child = try TrialChild(exe, ["--peer", fault, tmp.path])
        let owner = FakeOwner(child, fault)
        let guardian = Guardian(lock, owner, child, heartbeatMS: fault == "expiry" ? 1_500 : 85)
        let resident = ["resident", "independent"].contains(fault)
        var active = false, succeeded = false, sampled = false
        var terminal: WriterReceipt?, failure: TrialError?
        do {
            try guardian.run(fault == "partial" ? .proof : .desktop, seconds: resident ? 0 : fault == "expiry" ? 1 : 2,
                             resident: resident, stop: { sampled || ["stopped", "simultaneous", "noReceipt", "cleanup"].contains(fault) && active }, beforePause: {
                if fault == "preflight" { throw TrialError.inventory }
            }) { event in
                if case .sample(let sample) = event {
                    check(resident && sample.writes == 0)
                    sampled = true
                }
                if case .finished(let receipt) = event {
                    check(terminal == nil)
                    terminal = receipt
                }
                if case .active = event {
                    active = true
                    // Controller finishes and exits as the guard requests a stop.
                    // A complete, already-buffered receipt must survive EPIPE.
                    if fault == "simultaneous" || fault == "noReceipt" {
                        for _ in 0..<500 where child.pollExit() == nil { usleep(2_000) }
                        check(child.pollExit() == 0)
                    }
                }
            }
            succeeded = true
        } catch { failure = error as? TrialError }
        if fault == "cleanup" || fault == "interrupted" {
            check(failure == (fault == "cleanup" ? .incompleteReturn : .interruptedLayout))
            check(terminal?.stream == true && terminal?.frames == 2 && terminal?.issue == failure)
        }
        check(sampled == resident)
        guard succeeded == (resident || ["normal", "stopped", "expiry", "simultaneous"].contains(fault)) else {
            fatalError("Unexpected handoff outcome for \(fault)")
        }
        let paused = !["absent", "malformed", "preflight"].contains(fault)
        check(owner.outcome == (paused ? "CPR" : "C"))
        check(owner.reaps == paused && child.pollExit() != nil)
        if fault == "failedReturn" {
            check(try lock.state() == .armed)
            try lock.recover(pid: owner.pid, birth: owner.birth) {}
        }
        check(try lock.state() == .clean)
    }
    try checkInterlock(base)
    var rest = SessionRest()
    rest.wake(1)
    check(!rest.suspended && !rest.ready(999_000_000))
    rest.sleep()
    check(rest.suspended && !rest.ready(999_000_000))
    rest.wake(10)
    check(!rest.ready(650_000_009) && rest.ready(650_000_010))
    rest.sleep()
    check(!rest.ready(1_000_000_000))
    rest.wake(100)
    check(rest.ready(650_000_100))
    rest.resumed()
    check(!rest.suspended && !rest.ready(1_000_000_000))
    check(!Commission(.desktop, "", seconds: 0, fixture: nil).valid)
    check(!Commission(.proof, "", seconds: 0, fixture: nil, resident: true).valid)
    check(!Commission(.desktop, "", seconds: 0, fixture: 99, resident: true).valid)
    check(!Commission(.desktop, "", seconds: 7, fixture: nil, independent: true).valid)
    check(!Commission(.desktop, "", seconds: 2, fixture: nil).accepts(Commission.running, now: 1))
    print("PASS · independent guard, 19 process paths including simultaneous exit, expiry, stalled/dead writer, lost incumbent and failed recovery")
}

private func checkInterlock(_ base: Int32) throws {
    let leader = try Interlock(directory: base)
    let id = try leader.prepare(pid: getpid(), birth: 17)
    let contender = try Interlock(directory: base)
    refuses { _ = try contender.prepare(pid: getpid(), birth: 18) }
    let peer = try Interlock(directory: base)
    try peer.enter(id)
    try leader.arm()
    try peer.ensure(.armed)
    try contender.requestStop()
    refuses { try peer.ensure(.armed) }
    try peer.ensure(.armed, cleaning: true)
    withExtendedLifetime(peer) {
        refuses { try leader.recover(pid: getpid(), birth: 17) { fatalError("Resumed with outstanding writer") } }
    }
    // Simulate loss of both lock holders. Only a matching server generation
    // can be recovered and a second request must be a no-op.
}

func checkAbandoned() throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: tmp) }
    let fd = open(tmp.path, O_DIRECTORY | O_RDONLY | O_NOFOLLOW)
    check(fd >= 0)
    defer { close(fd) }
    try checkInterlock(fd)
    let backup = try Interlock(directory: fd)
    refuses { _ = try backup.prepare(pid: getpid(), birth: 17) }
    refuses { try backup.recover(pid: getpid(), birth: 18) { fatalError("generation") } }
    var count = 0
    for _ in 1...2 { try backup.recover(pid: getpid(), birth: 17) { count += 1 } }
    check(count == 1)
}
