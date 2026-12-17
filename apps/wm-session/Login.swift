import AppKit
import BarChild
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

/// A native login starts without a vendor or a prior desktop to import.
/// Distinguish that from a failed connection to a running application.
final class IndependentStart: Pausable {
    let pid: pid_t = 0
    let birth: UInt64 = 0

    static var absent: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: "bobko.aerospace").isEmpty
    }
    static func exclusive() throws {
        guard absent else { throw TrialError.lost }
    }

    func confirm() throws { try Self.exclusive() }
    func pause() throws { try Self.exclusive() }
    func checkRelease() throws { try Self.exclusive() }
}

struct SessionHealth: Codable {
    enum Phase: String, Codable { case checking, starting, active, waiting, stopped, failed }
    var phase: Phase
    var checked = Clock.now
    var independent = false
    var shortcuts = 0
    var expectedShortcuts: Int?
    var profileRevision: String?
    var screens = 0
    var imported = 0
    var costs: [Cost] = []
    var latest: WriterReceipt?
    var problem: TrialError?
    var rebinds: Int?
    var lastInterruption: TrialError?
    var lastActiveInterruption: TrialError?
    var lastWorkerFrameIssue: TrialError?
    var startupWithheld: Bool?

    // One health sample, no identities, titles, coordinates or keystrokes. An
    // interrupted write leaves the previous record, whose age stays visible.
    private static func path() throws -> URL {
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

    static func startupFile() throws -> PinnedFile {
        guard let snapshot = ProfileSnapshot.installed else { throw TrialError.lease }
        _ = try snapshot.helper(.network)
        return try PinnedFile(snapshot.helper(.login).path, sha: ProfileSnapshot.Helper.login.pin(for: snapshot.profile))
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
        guard !Shortcut.installed.isEmpty else { throw TrialError.shortcut }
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
        var started = false
        while !stop() {
            do {
                try session(&record, started: &started, stop: stop)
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
                }
                record.shortcuts = 0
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
                while !stop(), Clock.now < until { usleep(50_000) }
            }
        }
        record.phase = .stopped
        record.problem = nil
        record.shortcuts = 0
        record.save()
    }

    @MainActor private static func session(_ record: inout SessionHealth, started: inout Bool,
                                           stop: () -> Bool) throws {
        try checkInstallation()
        guard let snapshot = ProfileSnapshot.installed else { throw TrialError.shortcut }
        record.profileRevision = snapshot.revision
        record.expectedShortcuts = Shortcut.installed.count
        let locks = try Interlock()
        let seed: Inventory?
        let authority: any Pausable
        if IndependentStart.absent {
            // This process blocks in the watchdog and does not pump AppKit.
            // After docking its NSScreen cache can describe the *old* desk
            // indefinitely. Only the new controller may sample AppKit here.
            seed = nil
            authority = IndependentStart()
        } else {
            // Only the initial migration may retire a running incumbent.
            // Never fight a different WM started after the native cut.
            guard !started else { throw TrialError.lost }
            let inc = try Incumbent()
            let mode = try inc.mode()
            try WindowSession.eligible()
            seed = mode == .enabled
                ? try Inventory(displays: DisplayCut(session: SessionID(UUID().uuidString))) : nil
            authority = Migration(inc, mode: mode)
        }
        record.independent = seed == nil
        let coldStart = seed == nil && !started && authority is IndependentStart
            && snapshot.profile.integrations.contains(.loginApps) && (try? needsStartup()) == true
        let writer = try WindowSession.worker()
        let guardian = Guardian(locks, authority, writer)
        record.phase = .starting
        record.save()
        var counters: [Sampler] = []
        var lastSample: UInt64 = 0
        var lastReport: UInt64 = 0
        func meters() -> [Sampler] {
            [Sampler("guard-and-writer", [getpid(), writer.pid])].compactMap { $0 }
        }
        try guardian.run(.desktop, seconds: 0, expectedShortcuts: Shortcut.installed.count,
                         profileRevision: snapshot.revision, resident: true, stop: stop, beforePause: {
            // A one-time transfer must also revalidate the imported census
            // in its original process before relinquishing the old writer.
            if authority is Migration { try WindowSession.eligible() }
            if let seed {
                try seed.displays.validate()
                let server = try ServerCut()
                let after = try seed.compare(server)
                guard after.homes, after.front, after.frames == seed.residents.count else {
                    throw TrialError.inventory
                }
                // Seed even if the first native layout is interrupted or
                // constrained. The future writer must re-match every row.
                let cache = try Checkpoints()
                let desk = try seed.proposed(server)
                var observed: [ManagedWindow: Rect] = [:]
                for item in seed.residents.values { observed[item.id] = try item.read(server) }
                try NativeLedger(desk, frames: observed, login: cache.login).save(cache.url)
            }
        }, report: { event in
            let now = Clock.now
            switch event {
            case .ready(let screens, let count):
                record.screens = screens
                record.imported = count
            case .active(let count):
                if let issue = record.problem {
                    Activity.record(.info, .recovered, Cause(rawValue: issue.rawValue) ?? .unknown)
                } else { Activity.record(.info, .ready) }
                record.phase = .active
                record.shortcuts = count
                record.problem = nil
                record.latest = nil
                record.costs = []
                started = true
                if coldStart {
                    record.startupWithheld = (try? startupFile()) == nil
                    // One cold login only. Keep the Tailscale startup
                    // wait off the watchdog and reap the exact child.
                    DispatchQueue.global(qos: .utility).async {
                        guard let file = try? startupFile(),
                              let child = try? BarChild.launch(file.path, ["halcyon"]) else {
                            Activity.record(.warning, .applicationStart, .unavailable)
                            return
                        }
                        var code: Int32 = 0
                        while waitpid(child, &code, 0) < 0 && errno == EINTR {}
                        if code != 0 { Activity.record(.warning, .applicationStart, .failed) }
                    }
                }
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
        let incumbent: String
        let state: String
        let held: Bool
        let secondsAgo: Double?
        let active: Bool
        let login: SessionHealth?
    }

    static func status(json: Bool) throws {
        let lock = try Interlock()
        let incumbent = IndependentStart.absent ? "absent" : String(describing: try Incumbent().mode())
        let state = try lock.state()
        let held = try lock.held()
        let record = SessionHealth.read()
        let now = Clock.now
        let age = record.flatMap { $0.checked <= now ? Double(now - $0.checked) / 1e9 : nil }
        let active = held && record?.phase == .active && state == .armed
            && (record?.shortcuts ?? 0) > 0 && record?.shortcuts == record?.expectedShortcuts &&
            (age ?? .infinity) < 35 && incumbent == "absent"
        if json {
            let value = LiveStatus(incumbent: incumbent, state: String(describing: state),
                                   held: held, secondsAgo: age, active: active, login: record)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            print(String(decoding: try encoder.encode(value), as: UTF8.self))
        } else {
            print("AeroSpace · \(incumbent)   Halcyon WM · \(active ? "active" : String(describing: state))")
            if active, let record {
                let display = record.screens == 1 ? "display" : "displays"
                print("\(record.screens) \(display) · \(record.shortcuts) shortcuts · \(record.independent ? "native login" : "imported desktop")")
                if let outline = record.latest?.outline {
                    print("Focus outline · \(outline.phase.rawValue) at last sample · \(outline.confirmations) confirmed · \(outline.holds) held")
                }
                if let n = record.latest?.navigation {
                    print("Selections · \(n.verified) verified · \(n.unchanged ?? 0) unchanged · \(n.withheld) withheld")
                    if n.cursorMatched != nil || n.cursorUnconfirmed != nil || n.cursorWithheld != nil {
                        print("Cursor · \(n.cursorMatched ?? 0) matched · \(n.cursorUnconfirmed ?? 0) unconfirmed · \(n.cursorWithheld ?? 0) withheld")
                    }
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
            if record?.startupWithheld == true { print("Background startup hook unavailable") }
            if let n = record?.rebinds, let issue = record?.lastInterruption {
                print("Native rechecks · \(n) · most recent \(issue.rawValue)")
                if let cause = record?.lastActiveInterruption, cause != issue {
                    print("Last active worker interruption · \(cause.rawValue)")
                }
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
                print("Automatic placement held · \(n) unconfirmed windows left alone until closed or replaced")
            }
            if record?.latest?.checkpointFailed == true { print("Workspace checkpoint unavailable") }
            if let z = record?.latest?.floating {
                print("Floating order · \(z.verified)/\(z.submitted) raises verified · \(z.unconfirmed) unconfirmed")
            }
            if let launches = record?.latest?.launches, let input = launches.input {
                print("App launches · \(input.received) received · \(launches.requested) sent · \(launches.placed) placed")
                if let count = launches.withheld, let reason = launches.lastWithheld {
                    print("Withheld launches · \(count) · most recent \(reason.rawValue)")
                }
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
                if let issue = counters.lastIssue { print("Last frame issue · \(issue.rawValue)") }
            }
        }
    }
}
