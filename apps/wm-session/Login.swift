import AppKit
import BarSession
import Darwin
import DesktopCore
import DesktopProfile
import Foundation
import HalcyonActivity
import OwnerDesktop
import WindowPlanner

extension DisplayCut {
    func newDesktop() throws -> OwnerDesk {
        try OwnerDesk(session: session, screens: screens, visible: banks.prefix(screens.count).map { $0[0] },
                      selected: banks[0][0], adopting: [], focused: nil, banks: banks)
    }
}

struct SessionHealth: Codable {
    enum Phase: String, Codable { case checking, starting, active, waiting, stopped, failed }
    var phase: Phase
    var checked = Clock.now
    var independent = false
    var profileRevision: String?
    var screens = 0
    var costs: [Cost] = []
    var latest: WriterReceipt?
    var problem: TrialError?
    var rebinds: Int?
    var lastInterruption: TrialError?
    var lastActiveInterruption: TrialError?
    var lastWorkerFrameIssue: TrialError?
    /// The last commands before the last active worker stopped.
    var lastActiveTrail: [CommandTrace]?

    // One health sample, no identities, titles, coordinates or keystrokes. An
    // interrupted write leaves the previous record, whose age stays visible.
    fileprivate static func path() throws -> URL {
        let base = try RailEndpoint.path()
        return URL(fileURLWithPath: base).deletingLastPathComponent().appendingPathComponent("halcyon-wm-v1.health")
    }
    mutating func save() {
        checked = Clock.now
        do {
            let data = try JSONEncoder().encode(self)
            guard data.count < 32_768 else { return }
            try data.write(to: Self.path(), options: .atomic)
        } catch { return }
    }
    static func read() -> Self? {
        guard let path = try? path() else { return nil }
        let fd = open(path.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_nlink == 1, (1..<32_768).contains(info.st_size) else { return nil }
        var buffer = [UInt8](repeating: 0, count: Int(info.st_size))
        guard Darwin.read(fd, &buffer, buffer.count) == buffer.count else { return nil }
        return try? JSONDecoder().decode(Self.self, from: Data(buffer))
    }
}

enum LoginWM {
    static var executable: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/Halcyon WM.app/Contents/MacOS/halcyon-wm").path
    }

    static func installedParent(_ parent: Lifetime) -> Bool {
        var data = proc_bsdinfo()
        let size = MemoryLayout.size(ofValue: data)
        return (try? parent.executable()) == executable &&
            proc_pidinfo(parent.pid, PROC_PIDTBSDINFO, 0, &data, Int32(size)) == size &&
            data.pbi_ppid == 1 && data.pbi_uid == getuid() && parent.current
    }

    static var installed: Bool {
        getppid() == 1 && getuid() != 0 && getuid() == geteuid()
            && (try? Lifetime(getpid()).executable()) == executable
            && Bundle.main.bundleIdentifier == "io.halcyon.wm"
    }

    private static func needsStartup() throws -> Bool {
        let cache = try Checkpoints()
        return NativeLedger.read(cache.url, login: cache.login) == nil
    }

    static func hasCheckpoint() -> Bool {
        (try? needsStartup()) == false
    }

    @MainActor private static func checkInstallation() throws {
        guard installed else { throw TrialError.lease }
        guard ProfileSnapshot.installed != nil else { throw TrialError.incompatible }
        guard NativeWindow.trusted else { throw TrialError.access }
    }

    // Separate short-lived login-check job. No key registration or writes.
    @MainActor static func preflight() throws {
        try checkInstallation()
        try WindowSession.eligible()
        let topology = try DisplayCut(session: SessionID(UUID().uuidString))
        _ = try topology.newDesktop()
    }

    @MainActor static func run() throws {
        guard installed else { throw TrialError.lease }
        Activity.start(.wm)
        defer { Activity.finish() }
        var lastRetry: TrialError?
        var record = SessionHealth(phase: .checking)
        record.save()
        let interrupts = Interrupts()
        let stop = { interrupts.cancelled.load(ordering: .acquiring) }
        var lifecycle = ResidentLifecycle()
        while !stop() {
            do {
                try session(&record, finish: lifecycle.unfinished, stop: stop)
                if !stop() { throw TrialError.controller }
            } catch {
                if stop() { break }
                let issue = error as? TrialError ?? .controller
                let cause = Cause(rawValue: issue.rawValue) ?? .unknown
                record.problem = issue
                record.lastInterruption = issue
                // A held key during re-entry must not mask why the
                // active worker first relinquished its lease.
                if record.phase == .active {
                    record.lastActiveInterruption = issue
                    // Only a matching terminal receipt belongs here. The
                    // last frame issue can predate the interruption.
                    record.lastWorkerFrameIssue = record.latest?.failure == issue ? record.latest?.recovery?.lastIssue : nil
                    record.lastActiveTrail = record.latest?.trail
                    lifecycle.left(halfway: record.latest?.interrupted == true, at: Clock.now)
                }
                guard let wait = lifecycle.next(issue, wasActive: record.phase == .active) else {
                    Activity.record(issue == .writerCrash ? .crash : .error, .failed, cause)
                    record.phase = .failed
                    record.save()
                    throw issue
                }
                if record.phase == .active || lastRetry != issue {
                    Activity.record(.warning, record.phase == .active ? .interrupted : .retrying, cause)
                }
                lastRetry = issue
                record.rebinds = lifecycle.rebinds
                record.phase = .waiting
                record.save()
                // Never queue a user command here. Every attempt uses new
                // locks, peer, epoch, observations and permission checks.
                let until = Clock.now + wait
                // A button or password entry ends by itself, so start as it does. A fresh worker looks again after two seconds.
                let limit = issue == .heldInput || issue == .secureEntry ? until + 2 * Clock.second : until
                while !stop(), Clock.now < until || (Clock.now < limit && WindowSession.inputHeld != nil) { usleep(50_000) }
            }
        }
        record.phase = .stopped
        record.problem = nil
        record.save()
    }

    @MainActor private static func session(_ record: inout SessionHealth, finish: Bool, stop: () -> Bool) throws {
        try checkInstallation()
        guard let snapshot = ProfileSnapshot.installed else { throw TrialError.incompatible }
        record.profileRevision = snapshot.revision
        let locks = try Interlock()
        // This process blocks in the watchdog and does not pump AppKit.
        // After docking its NSScreen cache can describe the *old* desk
        // indefinitely. Only the new controller may sample AppKit here.
        // Files still reads this field from the health record.
        record.independent = true
        let writer = try WindowSession.worker()
        let guardian = Guardian(locks, writer)
        record.phase = .starting
        record.save()
        var counters: [Sampler] = []
        var lastSample: UInt64 = 0
        var lastReport: UInt64 = 0
        func meters() -> [Sampler] {
            [Sampler("guard-and-writer", [getpid(), writer.pid])].compactMap { $0 }
        }
        try guardian.run(profileRevision: snapshot.revision, finish: finish, stop: stop, report: { event in
            let now = Clock.now
            switch event {
            case .ready(let screens):
                record.screens = screens
            case .active:
                if let issue = record.problem {
                    Activity.record(.info, .recovered, Cause(rawValue: issue.rawValue) ?? .unknown)
                } else { Activity.record(.info, .ready) }
                record.phase = .active
                record.problem = nil
                record.latest = nil
                record.costs = []
                counters = meters()
                counters.forEach { $0.read() }
                lastSample = now
                lastReport = now
                record.save()
            case .beat:
                if now >= lastSample + Clock.second {
                    counters.forEach { $0.read() }
                    lastSample = now
                }
                if now >= lastReport + 15 * Clock.second {
                    record.costs = counters.compactMap { $0.report() }
                    record.save()
                    counters = meters()
                    counters.forEach { $0.read() }
                    lastReport = now
                }
            case .sample(let sample):
                WMDiagnostics.update(sample, after: record.latest)
                record.latest = sample
            case .finished(let receipt):
                WMDiagnostics.update(receipt, after: record.latest)
                record.latest = receipt
                record.save()
            default: break
            }
        })
    }
}

extension WindowSession {
    private struct LiveStatus: Encodable {
        let state: String
        let held: Bool
        let secondsAgo: Double?
        let active: Bool
        let login: SessionHealth?
        let stack: [Stacked]
        let trace: WindowTrace?
    }

    /// One on-screen normal window, front to back, as the WindowServer orders it now. Join
    /// `window` with `login.latest.desk` to see what the WM believes. Never a title.
    private struct Stacked: Encodable {
        let window: UInt32
        let pid: Int32
        let bundle: String?
        let frame: [Int]

        static func current() -> [Stacked] {
            let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] ?? []
            return rows.compactMap { row in
                guard row[kCGWindowLayer as String] as? Int == 0, let number = row[kCGWindowNumber as String] as? UInt32,
                      let pid = row[kCGWindowOwnerPID as String] as? Int32,
                      let b = row[kCGWindowBounds as String] as? [String: Double] else { return nil }
                let frame = [b["X"], b["Y"], b["Width"], b["Height"]].map { Int($0 ?? 0) }
                return Stacked(window: number, pid: pid, bundle: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
                               frame: frame)
            }
        }
    }

    static func status(json: Bool) throws {
        let lock = try Interlock()
        let state = try lock.state()
        let held = try lock.held()
        let record = SessionHealth.read()
        let now = Clock.now
        let age = record.flatMap { $0.checked <= now ? Double(now - $0.checked) / 1e9 : nil }
        let active = held && record?.phase == .active && state == .armed && (age ?? .infinity) < 35
        let trace = try? WindowTrace.read(WindowTrace.url(beside: SessionHealth.path()))
        if json {
            let value = LiveStatus(state: String(describing: state),
                                   held: held, secondsAgo: age, active: active, login: record, stack: Stacked.current(), trace: trace)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            print(String(decoding: try encoder.encode(value), as: UTF8.self))
        } else {
            print("Halcyon WM · \(active ? "active" : String(describing: state))")
            if active, let record {
                let display = record.screens == 1 ? "display" : "displays"
                print("\(record.screens) \(display)")
                if let outline = record.latest?.outline {
                    print("Focus outline · \(outline.phase.rawValue) at last sample · \(outline.confirmations) confirmed · \(outline.holds) held")
                }
                if let n = record.latest?.navigation {
                    print("Selections · \(n.verified) verified · \(n.unchanged ?? 0) unchanged · \(n.withheld) withheld")
                    if n.cursorMatched != nil || n.cursorUnconfirmed != nil || n.cursorWithheld != nil {
                        print("Cursor · \(n.cursorMatched ?? 0) matched · \(n.cursorUnconfirmed ?? 0) unconfirmed · \(n.cursorWithheld ?? 0) withheld")
                    }
                }
                if let last = trace?.receiver?.last, last.way == .refused {
                    print("Empty workspace \(last.slot) · the previous app kept the keyboard")
                }
                for w in trace?.unmanaged ?? [] {
                    let name = NSRunningApplication(processIdentifier: w.pid)?.localizedName ?? "pid \(w.pid)"
                    print("On no workspace · \(name) · window \(w.window) · \(w.reason.rawValue)")
                }
                for d in record.latest?.departed ?? [] where d.onScreen && !d.hidden {
                    let when = Date(timeIntervalSince1970: Double(d.at) / 1000).formatted(date: .omitted, time: .standard)
                    print("Released while visible \(when) · window \(d.window) · pid \(d.pid) · unmanaged until it closes")
                }
                for c in record.latest?.trail?.suffix(5) ?? [] {
                    let when = Date(timeIntervalSince1970: Double(c.at) / 1000).formatted(date: .omitted, time: .standard)
                    let veto = c.stamped == c.dispatched ? "" : " · activation moved"
                    print("Command \(when) · \(c.route)\(c.chosen ? " (launcher)" : "") · \(c.outcome)\(veto)")
                }
                if let a = record.latest?.launches.discovery {
                    print("Outside shortcuts · \(a.placed) placed · \(a.background) without focus · \(a.numbered) exact number joins")
                    if let ns = a.verifiedNS {
                        print(String(format: "First observed to verified · %.1f ms median · %.1f ms p95 · %d samples",
                                     Double(ns.median) / 1e6, Double(ns.p95) / 1e6, a.samples))
                    }
                }
                if let cost = record.costs.first {
                    print(String(format: "WM + guard · %.2f%% CPU · %.2f MiB median physical memory",
                                 cost.cpuPercent, Double(cost.physicalBytes.median) / 1_048_576))
                }
            } else if let problem = record?.problem { print("Last login attempt · " + problem.rawValue) }
            if let n = record?.rebinds, let issue = record?.lastInterruption {
                print("Native rechecks · \(n) · most recent \(issue.rawValue)")
                if let cause = record?.lastActiveInterruption, cause != issue {
                    print("Last active worker interruption · \(cause.rawValue)")
                }
                if let last = record?.lastActiveTrail?.last { print("Command before it · \(last.route) · \(last.outcome)") }
                if let frame = record?.lastWorkerFrameIssue {
                    print("Previous worker’s last frame issue · \(frame.rawValue)")
                }
            }
            if let c = record?.latest?.closes {
                print("Closes · \(c.sent) requested · \(c.removed) gone · \(c.hidden) hidden · \(c.pending) pending · \(c.unresolved) unconfirmed · \(c.noReply) without reply")
                if c.focusReturned != nil || c.focusWithheld != nil || c.focusUnconfirmed != nil {
                    print("Focus after close · \(c.focusReturned ?? 0) verified · \(c.focusWithheld ?? 0) withheld · \(c.focusUnconfirmed ?? 0) unconfirmed")
                }
            }
            if let f = record?.latest?.refusals, let issue = f.last {
                print("Requests held · \(f.count) · most recent \(issue.rawValue)")
            }
            if let n = record?.latest?.unmatched, n > 0 {
                print("Workspace recovery · \(n) saved assignments awaiting confirmation")
            }
            if let report = record?.latest?.recovery, let gaps = report.gaps {
                let reasons = gaps.map { "\($0.count) \($0.reason.rawValue)" }.joined(separator: " · ")
                print("At reconnect · \(reasons) · \(report.rejoined ?? 0) rejoined later")
            }
            if let n = record?.latest?.heldArrivals, n > 0 {
                func text(_ r: Rect) -> String { "\(r.width)×\(r.height) at \(r.x),\(r.y)" }
                let apps = (record?.latest?.held ?? []).map { item in
                    let pid = item.pid, name = NSRunningApplication(processIdentifier: pid)?.localizedName
                    return (name.map { "\($0) (pid \(pid))" } ?? "pid \(pid)") + (item.dispute.map {
                        " · \($0.issue.rawValue): was \(text($0.before)), asked for \(text($0.asked)), then " + ($0.seen.isEmpty ? "unread" : $0.seen.map(text).joined(separator: ", then "))
                    } ?? "") + (item.retry ? " · one more try once it settles" : " · left alone until closed or replaced")
                }
                print("Automatic placement held · \(n) unconfirmed \(n == 1 ? "window" : "windows")"
                      + (apps.isEmpty ? "" : " · " + apps.joined(separator: ", ")))
            }
            if record?.latest?.checkpointFailed == true { print("Workspace checkpoint unavailable") }
            if let z = record?.latest?.floating {
                print("Floating order · \(z.verified)/\(z.submitted) repairs verified · \(z.unconfirmed) unconfirmed")
                if z.quiet + z.raised > 0 {
                    print("Focus beneath a float · \(z.quiet) kept in place · \(z.raised) raised instead")
                }
            }
            if let launches = record?.latest?.launches, let input = launches.input {
                print("App launches · \(input.received) received · \(launches.requested) sent · \(launches.placed) placed")
                if let count = launches.withheld, let reason = launches.lastWithheld {
                    print("Withheld launches · \(count) · most recent \(reason.rawValue)")
                }
                if let wait = launches.stream { print("Moonlight without a workspace · last waited on \(wait.rawValue)") }
                if input.busy + input.deferred + input.displaced + input.expired > 0 {
                    print("Launch queue · \(input.busy) busy · \(input.deferred) waits · "
                          + "\(input.displaced) displaced · \(input.expired) expired while waiting")
                }
            }
            if record?.latest?.recovery?.observedSplit == true {
                print("Reopen · recovered split visibility without moving or focusing windows")
            }
            if let counters = record?.latest?.recovery, counters.lastIssue != nil || counters.resumed > 0 {
                print("Recovery · \(counters.resumed) continued · \(counters.restored) kept previous workspace · "
                      + "\(counters.constrainedArrivals) constrained arrivals floated")
                if let fitted = counters.fittedSplits { print("Adjusted splits · \(fitted)") }
                if let kept = counters.keptTiles { print("Tiles left at the app's own size · \(kept)") }
                if let issue = counters.lastIssue { print("Last frame issue · \(issue.rawValue)") }
            }
        }
    }
}
