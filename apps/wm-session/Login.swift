import AppKit
import BarChild
import BarSession
import Darwin
import DesktopCore
import Foundation
import OwnerDesktop

extension DisplayCut {
    func newDesktop() throws -> OwnerDesk {
        try OwnerDesk(session: session, screens: screens, visible: screens.count == 1 ? [1] : [1, 11],
                      selected: 1, adopting: [], focused: nil)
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

    // Only called with both locks after release of the platform handles.
    // A normal return from a warm handoff uses Migration.resume instead.
    func resume() throws {
        if Self.absent {
            try Incumbent.openBackup()
        }
        let deadline = Clock.now + 8 * Clock.second
        repeat {
            if let owner = try? Incumbent(), (try? owner.mode()) == .enabled { return }
            usleep(150_000)
        } while Clock.now < deadline
        throw TrialError.restoreFailed
    }
}

struct SessionHealth: Codable {
    enum Phase: String, Codable { case checking, ready, starting, active, returned, stopped, failed }
    var phase: Phase
    var checked = Clock.now
    var independent = false
    var shortcuts = 0
    var screens = 0
    var imported = 0
    var costs: [Cost] = []
    var latest: WriterReceipt?
    var problem: TrialError?

    // No disk history, identities, titles, coordinates or keystrokes. An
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
        let home = FileManager.default.homeDirectoryForCurrentUser
        let root = home.appendingPathComponent(".config/aerospace/aerospace.toml")
            .resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        return try PinnedFile(root.appendingPathComponent("scripts/desktop-startup.sh").path,
                              sha: "190c024d9524bd639fa2670e8967f0e095aeb58b1b991eec611e4710c07fdc4e")
    }

    @MainActor static func preflight() throws {
        guard installed else { throw TrialError.lease }
        // Separate ephemeral job. No AX calls, key registrations or window
        // manager requests. This tests the app's own Accessibility grant.
        guard NativeWindow.trusted else { throw TrialError.access }
        try WindowSession.eligible()
        _ = try startupFile()
        let topology = try DisplayCut(session: SessionID(UUID().uuidString))
        _ = try topology.newDesktop()
    }

    @MainActor static func run() throws {
        guard installed else { throw TrialError.lease }
        var record = SessionHealth(phase: .checking)
        record.save()
        let interrupts = Interrupts()
        do {
            let stop = { interrupts.cancelled.load(ordering: .acquiring) }
            let readyBy = Clock.now + 60 * Clock.second
            while !stop() && Clock.now < readyBy {
                if NativeWindow.trusted && (try? WindowSession.eligible()) != nil { break }
                usleep(500_000)
            }
            guard !stop() else { throw TrialError.cancelled }
            try preflight()
            let topology = try DisplayCut(session: SessionID(UUID().uuidString))
            let locks = try Interlock()
            guard try locks.state() == .clean else { throw TrialError.unrecovered }
            let migration: Migration?
            let seed: Inventory?
            let authority: any Pausable
            if IndependentStart.absent {
                try IndependentStart.exclusive()
                migration = nil
                seed = nil
                authority = IndependentStart()
                record.independent = true
            } else {
                let inc = try Incumbent()
                guard try inc.mode() == .enabled else { throw TrialError.disabled }
                seed = try Inventory(displays: topology)
                let move = Migration(inc)
                migration = move
                authority = move
            }
            let writer = try WindowSession.worker()
            let guardian = Guardian(locks, authority, writer)
            record.phase = .starting
            record.save()
            var counters: [Sampler] = []
            var lastSample: UInt64 = 0
            var lastReport: UInt64 = 0
            func meters() -> [Sampler] {
                let streams = [migration?.streamPID, Sampler.stream(of: writer.pid)].compactMap { $0 }
                return [
                    Sampler("guard-and-writer", [getpid(), writer.pid]),
                    migration.flatMap { Sampler("suspended-incumbent", [$0.pid]) },
                    streams.isEmpty ? nil : Sampler("compatibility-streams", streams),
                ].compactMap { $0 }
            }
            try guardian.run(.desktop, seconds: 0, resident: true, stop: stop, beforePause: {
                try WindowSession.eligible()
                try topology.validate()
                if let seed {
                    let after = try seed.compare(ServerCut())
                    guard after.homes, after.front, after.frames == seed.residents.count else {
                        throw TrialError.inventory
                    }
                } else { try IndependentStart.exclusive() }
            }, report: { event in
                let now = Clock.now
                switch event {
                case .ready(let screens, let count):
                    record.screens = screens
                    record.imported = count
                case .active(let count):
                    record.phase = .active
                    record.shortcuts = count
                    if record.independent {
                        // One cold login only. Keep the Tailscale startup
                        // wait off the watchdog and reap the exact child.
                        DispatchQueue.global(qos: .utility).async {
                            guard let file = try? startupFile(),
                                  let child = try? BarChild.launch(file.path, ["halcyon"]) else { return }
                            var code: Int32 = 0
                            while waitpid(child, &code, 0) < 0 && errno == EINTR {}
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
                case .sample(let sample): record.latest = sample
                case .finished(let receipt):
                    record.latest = receipt
                    record.save()
                default: break
                }
            })
            record.phase = guardian.restored ? .returned : .stopped
            record.save()
        } catch {
            record.phase = .failed
            record.problem = error as? TrialError ?? .controller
            record.save()
            // Never begin a second handoff or relaunch over a live writer.
            // Once armed, the guardian alone is responsible for recovery.
            if !interrupts.cancelled.load(ordering: .acquiring), IndependentStart.absent,
               let lock = try? Interlock(), (try? lock.state()) == .clean {
                try? lock.recoverIdle { try IndependentStart().resume() }
            }
            throw error
        }
    }
}
extension WindowSession {
    private struct LiveStatus: Encodable {
        let incumbent: String
        let state: String
        let secondsAgo: Double?
        let active: Bool
        let login: SessionHealth?
    }

    static func status(json: Bool) throws {
        let lock = try Interlock()
        let incumbent = IndependentStart.absent ? "absent" : String(describing: try Incumbent().mode())
        let state = try lock.state()
        let record = SessionHealth.read()
        let now = Clock.now
        let age = record.flatMap { $0.checked <= now ? Double(now - $0.checked) / 1e9 : nil }
        let active = record?.phase == .active && state == .armed && record?.shortcuts == 56 &&
            (age ?? .infinity) < 35 && (incumbent == "disabled" || incumbent == "absent")
        if json {
            let value = LiveStatus(incumbent: incumbent, state: String(describing: state),
                                   secondsAgo: age, active: active, login: record)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            print(String(decoding: try encoder.encode(value), as: UTF8.self))
        } else {
            print("AeroSpace · \(incumbent)   Halcyon WM · \(active ? "active" : String(describing: state))")
            if active, let record {
                let display = record.screens == 1 ? "display" : "displays"
                print("\(record.screens) \(display) · \(record.shortcuts) shortcuts · \(record.independent ? "native login" : "imported desktop")")
                if let cost = record.costs.first {
                    print(String(format: "WM + guard · %.2f%% CPU · %.2f MiB median physical memory",
                                 cost.cpuPercent, Double(cost.physicalBytes.median) / 1_048_576))
                }
            } else if let problem = record?.problem { print("Last login attempt · " + problem.rawValue) }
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
            if let counters = record?.latest?.recovery, counters.lastIssue != nil || counters.resumed > 0 {
                print("Recovery · \(counters.resumed) continued · \(counters.restored) kept previous workspace · "
                      + "\(counters.constrainedArrivals) constrained launches floated")
                if let fitted = counters.fittedSplits { print("Adjusted splits · \(fitted)") }
                if let issue = counters.lastIssue { print("Last frame issue · \(issue.rawValue)") }
            }
        }
    }
}
