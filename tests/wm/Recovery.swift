import Darwin
import Foundation
import WindowSession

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
    if fault == "dock-between" {
        try Wire.report(.failed(.topology))
        return
    }
    try Wire.report(.ready(screens: fault.hasSuffix("-one") ? 1 : 2))
    guard case .begin = try Wire.next(until: end) else { exit(74) }
    try lock.ensure(.armed)
    if fault == "died" { exit(75) }
    if fault == "crashed" { _ = raise(SIGKILL) }
    if fault == "registration" {
        try Wire.report(.active(shortcuts: 55))
        exit(76)
    }
    try Wire.report(.active(shortcuts: 56))
    if fault.hasPrefix("dock-") {
        try Wire.report(.beat)
        try Wire.report(.finished(WriterReceipt(writes: 0, frames: 1,
            failure: fault.contains("-detach-") ? .topology : nil)))
        return
    }
    if fault == "noReceipt" { exit(0) }
    if fault == "stall" { while true { usleep(50_000) } }
    if fault != "simultaneous" {
        try Wire.report(.sample(WriterReceipt(writes: 0, frames: 1)))
        try Wire.report(.beat)
        guard case .stop = try Wire.next(until: end) else { exit(77) }
    }
    let terminal = WriterReceipt(writes: 2, frames: 2, stream: true, interrupted: fault == "interrupted",
                                 failure: fault == "cleanup" ? .readback : nil)
    try Wire.report(.finished(terminal))
}

func checkRecovery() throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: tmp) }
    let base = open(tmp.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    check(base >= 0)
    defer { close(base) }
    let exe = Bundle.main.executableURL!.resolvingSymlinksInPath().path
    // Each row launches a real, unprivileged, headless peer. No accessibility
    // APIs or global session files in the qualification graph.
    let rows = ["normal", "died", "registration", "malformed", "stall", "crashed", "simultaneous", "noReceipt",
                "interrupted", "cleanup"]
    for fault in rows {
        let folder = tmp.appendingPathComponent(fault)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let root = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        defer { close(root) }
        let lock = try Interlock(directory: root)
        let child = try TrialChild(exe, ["--peer", fault, folder.path])
        let guardian = Guardian(lock, child, heartbeatMS: 85)
        var active = false, succeeded = false, sampled = false
        var terminal: WriterReceipt?, failure: TrialError?
        do {
            try guardian.run(expectedShortcuts: 56, stop: { sampled || fault == "simultaneous" && active }) { event in
                if case .sample(let sample) = event {
                    check(sample.writes == 0)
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
        check(sampled == ["normal", "interrupted", "cleanup"].contains(fault))
        guard succeeded == ["normal", "simultaneous"].contains(fault) else {
            fatalError("Unexpected session outcome for \(fault)")
        }
        check(child.pollExit() != nil)
        var status: Int32 = 0
        check(waitpid(child.pid, &status, WNOHANG) == -1 && errno == ECHILD)
        if fault == "noReceipt" { check(failure == .channel) }
        if ["died", "crashed"].contains(fault), failure != .writerCrash {
            fatalError("\(fault) was \(String(describing: failure)) with status \(child.pollExit() ?? -1)")
        }
        if fault == "stall" { check(failure == .timeout && child.pollExit() == SIGKILL) }
        check(try lock.state() == .dormant)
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
    print("PASS · login guard, \(rows.count) process paths including simultaneous exit, stalled/dead writer and missing receipt")
}

private func checkInterlock(_ base: Int32) throws {
    let leader = try Interlock(directory: base)
    let id = try leader.prepare()
    let contender = try Interlock(directory: base)
    refuses { _ = try contender.prepare() }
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
    check(try !next.held() && next.state() == .armed)
    let token = try next.prepare()
    check(try next.state() == .preparing)
    let writer = try Interlock(directory: fd)
    try writer.enter(token)
    try next.arm()
    try writer.ensure(.armed)
    // Guard disappears first, but this writer is still holding its lock.
    let another = try Interlock(directory: fd)
    withExtendedLifetime(writer) {
        check((try? another.held()) == true)
        refuses { _ = try another.prepare() }
    }
    print("PASS · exclusive reacquisition, stale cancellation fenced, missing guardian and writer")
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
        var pages = 0, active = false
        do {
            let lock = try Interlock(directory: base)
            let guardProcess = Guardian(lock, child)
            try guardProcess.run(expectedShortcuts: 56, report: { event in
                switch event {
                case .ready(let count): pages = count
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
        check(child.pollExit() != nil && (try? inspector.held()) == false)
        check(try inspector.state() == .dormant)
    }
    check(activeCounts == [1, 2, 1] && policy.rebinds == 4)
    print("PASS · 1 → unsettled → 2 → unsettled → 1, five fresh workers, no stale grants or overlapping writers")
}
