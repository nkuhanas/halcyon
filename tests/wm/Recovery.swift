import Darwin
import Foundation
import WindowSession

private final class FakeOwner: Pausable {
    private var native: Bool { fault == "independent" || fault.hasPrefix("dock-") }
    var pid: pid_t { native ? 0 : getpid() }
    var birth: UInt64 { native ? 0 : 12 }
    let actor: TrialChild
    let fault: String
    var outcome = ""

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
    let docking = fault.hasPrefix("dock-")
    if docking {
        check(grant.resident && grant.independent)
        if fault == "dock-between" {
            try Wire.report(.failed(.topology))
            return
        }
    }
    let screens = fault.hasSuffix("-one") ? 1 : 2
    try Wire.report(.ready(screens: screens, joined: grant.independent ? 0 : 8))
    guard case .begin(let until) = try Wire.next(until: end),
          grant.accepts(until, now: clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) else { exit(74) }
    if grant.resident {
        check(grant.independent == (fault == "independent" || docking) && until == Commission.running)
    }
    try lock.ensure(.armed)
    if fault == "died" { exit(75) }
    if fault == "crashed" { _ = raise(SIGKILL) }
    if fault == "registration" {
        try Wire.report(.active(shortcuts: 55))
        exit(76)
    }
    try Wire.report(.active(shortcuts: fault == "independent" ? 12 : 56))
    if docking {
        try Wire.report(.beat)
        try Wire.report(.finished(WriterReceipt(writes: 0, frames: 1,
            failure: fault.contains("-detach-") ? .topology : nil)))
        return
    }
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
                                 failure: fault == "cleanup" ? .readback : nil)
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
                  "malformed", "stall", "partial", "crashed", "expiry", "simultaneous", "noReceipt",
                  "interrupted", "cleanup", "resident", "independent"] {
        let folder = tmp.appendingPathComponent(fault)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let root = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        defer { close(root) }
        let lock = try Interlock(directory: root)
        let child = try TrialChild(exe, ["--peer", fault, folder.path])
        let owner = FakeOwner(child, fault)
        let guardian = Guardian(lock, owner, child, heartbeatMS: fault == "expiry" ? 1_500 : 85)
        let resident = ["resident", "independent"].contains(fault)
        var active = false, succeeded = false, sampled = false
        var terminal: WriterReceipt?, failure: TrialError?
        do {
            try guardian.run(fault == "partial" ? .proof : .desktop, seconds: resident ? 0 : fault == "expiry" ? 1 : 2,
                             expectedShortcuts: fault == "independent" ? 12 : 56, resident: resident,
                             stop: { sampled || ["stopped", "simultaneous", "cleanup"].contains(fault) && active },
                             beforePause: {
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
            check(failure == (fault == "cleanup" ? .readback : .interruptedLayout))
            check(terminal?.stream == true && terminal?.frames == 2 && terminal?.issue == failure)
        }
        check(sampled == resident)
        guard succeeded == (resident || ["normal", "stopped", "expiry", "simultaneous"].contains(fault)) else {
            fatalError("Unexpected handoff outcome for \(fault)")
        }
        let paused = !["absent", "malformed", "preflight"].contains(fault)
        check(owner.outcome == (paused ? "CP" : "C"))
        check(child.pollExit() != nil)
        var status: Int32 = 0
        check(waitpid(child.pid, &status, WNOHANG) == -1 && errno == ECHILD)
        if fault == "noReceipt" { check(failure == .channel) }
        if ["died", "crashed"].contains(fault), failure != .writerCrash {
            fatalError("\(fault) was \(String(describing: failure)) with status \(child.pollExit() ?? -1)")
        }
        if fault == "stall" { check(failure == .timeout && child.pollExit() == SIGKILL) }
        check(try lock.state() == (paused ? .dormant : .clean))
    }
    try checkDocking(tmp, exe)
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
    print("PASS · independent guard, 19 process paths including simultaneous exit, expiry, stalled/dead writer, blocked authority and no vendor return")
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
        refuses { try leader.release() }
    }
    // Simulate loss of both lock holders, leaving an armed record.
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
    let next = try Interlock(directory: fd)
    check(try !next.held())
    refuses { _ = try next.prepare(pid: getpid(), birth: 17) }
    let token = try next.prepare(pid: 0, birth: 0)
    check(try next.state() == .preparing)
    let writer = try Interlock(directory: fd)
    try writer.enter(token)
    try next.arm()
    try writer.ensure(.armed)
    // Guard disappears first, but this writer is still holding its lock.
    let another = try Interlock(directory: fd)
    withExtendedLifetime(writer) {
        check((try? another.held()) == true)
        refuses { _ = try another.prepare(pid: 0, birth: 0) }
    }
    print("PASS · exclusive native reacquisition, stale cancellation fenced, missing guardian and writer")
}

// One login lock directory across a real sequence of worker processes.
// A stale/partial display cut gets no activation. A complete one wins
// independently of the preceding controller's number of monitors.
private func checkDocking(_ root: URL, _ exe: String) throws {
    let directory = root.appendingPathComponent("dock")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
    let base = open(directory.path, O_DIRECTORY | O_NOFOLLOW | O_RDONLY)
    check(base >= 0)
    defer { close(base) }
    var policy = ResidentLifecycle()
    var activeCounts: [Int] = []
    for fault in ["dock-detach-one", "dock-between", "dock-detach-two", "dock-between", "dock-ok-one"] {
        let inspector = try Interlock(directory: base)
        check(try !inspector.held())
        let child = try TrialChild(exe, ["--peer", fault, directory.path])
        let owner = FakeOwner(child, fault)
        var pages = 0, active = false
        do {
            let lock = try Interlock(directory: base)
            let guardProcess = Guardian(lock, owner, child)
            try guardProcess.run(.desktop, seconds: 0, expectedShortcuts: 56, resident: true, report: { event in
                switch event {
                case .ready(let count, 0): pages = count
                case .active(56):
                    check(pages > 0 && !active && (try? inspector.held()) == true)
                    active = true
                    activeCounts.append(pages)
                case .finished(let receipt): check(receipt.writes == 0)
                default: break
                }
            })
            check(fault == "dock-ok-one")
        } catch let e as TrialError {
            check(e == .topology && fault != "dock-ok-one")
            check(policy.next(e, wasActive: active) == (active ? 250 : 500) * 1_000_000)
        }
        check(owner.outcome == (fault == "dock-between" ? "C" : "CP"))
        check(child.pollExit() != nil && (try? inspector.held()) == false)
        check(try inspector.state() == .dormant)
    }
    check(activeCounts == [1, 2, 1] && policy.rebinds == 4)
    print("PASS · 1 → unsettled → 2 → unsettled → 1, five fresh workers, no stale grants or overlapping writers")
}
