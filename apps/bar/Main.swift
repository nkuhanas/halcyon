import AppKit
import BarChild
import BarHardware
import BarSession
import DesktopProfile
import Foundation
import HalcyonActivity
import NativeBar

@main
enum Bar {
    static let usage = "Usage: tools/bar.sh start [1..1440 minutes] | status [--json] | stop"

    @MainActor
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        signal(SIGCHLD, SIG_DFL)
        var args = Array(CommandLine.arguments.dropFirst())
        guard let command = args.first else { print(usage); exit(64) }
        args.removeFirst()
        do {
            switch command {
            case "login" where args.isEmpty && getppid() == 1:
                try supervise(UUID(), 0, mode: .login)
            case "profile-check" where args.isEmpty:
                guard let snapshot = ProfileSnapshot.installed, Clients.installed else { throw SessionError.incompatible }
                print(snapshot.revision)
            case "preflight" where args.isEmpty:
                try preflight()
            case "start":
                guard args.count <= 1, let minutes = args.first.map(Int.init) ?? 0,
                      args.isEmpty || (1...1440).contains(minutes) else { print(usage); exit(64) }
                try start(minutes)
                try status(json: false)
            case "status" where args.isEmpty || args == ["--json"]:
                try status(json: !args.isEmpty)
            case "stop" where args.isEmpty: try stop()
            case "_supervise" where args.count == 2:
                guard isSocket(STDOUT_FILENO), let id = UUID(uuidString: args[0]),
                      let minutes = Int(args[1]), (0...1440).contains(minutes)
                else { throw SessionError.transport }
                try supervise(id, minutes)
            case "_panels" where args.count == 1:
                guard isSocket(STDIN_FILENO), isSocket(STDOUT_FILENO), let id = UUID(uuidString: args[0]),
                      let marker = try SessionFiles.local().lease(), marker.id == id, marker.phase == .preparing
                else { throw SessionError.transport }
                guard let mode = marker.mode else { throw SessionError.incompatible }
                try Panels.run(id: id, mode: mode)
            default: print(usage); exit(64)
            }
        } catch {
            let failure = error as? SessionError ?? .failed
            if command == "_supervise" { try? Channel.send(Data(failure.rawValue.utf8), to: STDOUT_FILENO) }
            if command == "_panels" { try? Channel.report(Signal(.failed)) }
            FileHandle.standardError.write(Data((failure.description + "\n").utf8))
            exit(1)
        }
    }

    private static func isSocket(_ fd: Int32) -> Bool {
        var info = stat()
        return fstat(fd, &info) == 0 && info.st_mode & S_IFMT == S_IFSOCK
    }

    private static func executable() throws -> String {
        guard let path = Bundle.main.executableURL?.resolvingSymlinksInPath().path, path.hasPrefix("/")
        else { throw SessionError.storage }
        return path
    }

    // Staging cannot claim the running bar's rail. Confirm receipt after launch.
    @MainActor
    private static func preflight() throws {
        guard Clients.installed else { throw SessionError.incompatible }
        let screens = NSScreen.screens
        let ids = screens.compactMap { $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 }
        guard !ids.isEmpty, ids.count == screens.count, Set(ids).count == ids.count, !ids.contains(0)
        else { throw SessionError.notReady }
        print("Ready · \(ids.count) displays · profile controls verified")
    }

    private static func start(_ minutes: Int) throws {
        let files = try SessionFiles.local()
        guard try files.lease() == nil else { throw SessionError.busy }
        let id = UUID()
        let (host, peer) = try Channel.pair()
        defer { close(host) }
        do {
            defer { close(peer) }
            _ = try BarChild.launch(executable(), ["_supervise", id.uuidString, String(minutes)],
                                    output: peer, detached: true)
        }
        guard try Channel.available(host, milliseconds: 18_000) else {
            try? files.requestStop(id)
            throw SessionError.timeout
        }
        var bytes = [UInt8](repeating: 0, count: 512)
        let n = Darwin.read(host, &bytes, bytes.count)
        guard n > 0 else { throw SessionError.failed }
        let reply = String(decoding: bytes.prefix(n), as: UTF8.self)
        guard reply == "ready" else { throw SessionError(rawValue: reply) ?? .failed }
        guard let record = try files.lease(), record.id == id, record.phase == .active else { throw SessionError.failed }
    }

    private static func supervise(_ id: UUID, _ minutes: Int, mode: Lease.Mode = .manual) throws {
        let session = Lease(id: id, minutes: minutes, now: BarChild.now, mode: mode)
        Activity.start(.bar)
        defer { Activity.finish() }
        var diagnostics = BarDiagnostics()
        do {
            let supervisor = try Supervisor(files: SessionFiles.local(), lease: session)
            try supervisor.run(executable: executable(), arguments: ["_panels", id.uuidString],
                               observe: { diagnostics.accept($0) }) {
                if mode == .manual { try Channel.send(Data("ready".utf8), to: STDOUT_FILENO) }
                Activity.record(.info, .ready)
            }
        } catch {
            Activity.record(.error, .failed, BarDiagnostics.reason(error))
            throw error
        }
    }

    private static func stop() throws {
        let files = try SessionFiles.local()
        guard let record = try files.lease() else {
            print("Halcyon bar is already stopped. No changes made.")
            return
        }
        guard record.mode != nil else { throw SessionError.incompatible }
        try files.requestStop(record.id)
        let end = BarChild.now + 12_000_000_000
        repeat {
            guard try files.lease()?.id == record.id else {
                print("Halcyon bar stopped.")
                return
            }
            do {
                try Supervisor.recover(record.id, files: SessionFiles.local())
                print("Cleared the previous bar session.")
                return
            } catch SessionError.busy {
                usleep(100_000)
            }
        } while BarChild.now < end
        throw SessionError.timeout
    }

    private struct Report: Encodable {
        let state: String
        let secondsLeft: UInt64?
        let checkedSecondsAgo: UInt64?
        let sessionSeconds: UInt64?
        let view: Health?
        let guardCPUUS: UInt64?
        let guardBytes: UInt64?
        let guardChildCPUUS: UInt64?
        let guardInterruptWakeups: UInt64?
        let mode: Lease.Mode?
    }

    private static func status(json: Bool) throws {
        let files = try SessionFiles.local()
        let session = try files.lease()
        var running = false
        if session != nil {
            do { try files.claim() } catch SessionError.busy { running = true }
        }
        let now = BarChild.now
        let remaining = session?.end.map { $0 > now ? ($0 - now) / 1_000_000_000 : 0 }
        let age = session.map { now >= $0.checked ? (now - $0.checked) / 1_000_000_000 : UInt64.max }
        let health = session?.health
        let state: String
        if let session {
            if session.mode == nil { state = "earlierTrial" }
            else if !running { state = "recoveryRequired" }
            else if session.phase == .active && (age ?? .max > 26) { state = "unconfirmed" }
            else { state = session.phase.rawValue }
        } else { state = "stopped" }
        if json {
            let report = Report(state: state, secondsLeft: remaining, checkedSecondsAgo: age,
                                sessionSeconds: session.map { ($0.checked &- $0.start) / 1_000_000_000 },
                                view: health, guardCPUUS: session?.supervisorCPUUS, guardBytes: session?.supervisorBytes,
                                guardChildCPUUS: session?.supervisorChildCPUUS,
                                guardInterruptWakeups: session?.supervisorInterruptWakeups,
                                mode: session?.mode)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            print(String(decoding: try encoder.encode(report), as: UTF8.self))
            return
        }
        if state == "stopped" {
            print("Halcyon bar is stopped.")
            return
        }
        guard state == "active", let health else {
            print("Halcyon bar · \(state). Check tools/bar-login.sh status.")
            return
        }
        print("Halcyon draws \(health.confirmed) of \(health.panels) bars · 34 pt · \(health.banks) workspace bank\(health.banks == 1 ? "" : "s")")
        print("Workspace source · " + Bank.source(native: health.nativeWM, usable: health.banks > 0))
        if let theme = health.theme { print("Theme · " + theme) }
        if let guardState = health.displayGuard { print("Keep-awake · " + guardState) }
        if !health.unavailable.isEmpty { print("Unavailable readings · " + health.unavailable.joined(separator: ", ")) }
        if health.freshCounts < health.banks { print("Some workspace counts are missing or stale.") }
        if health.controlFailures > 0 { print("Unconfirmed control requests · \(health.controlFailures)") }
        let lifetime = remaining.map { "Up to \(($0 + 59) / 60) min remaining" }
            ?? (session?.mode == .login ? "Starts at login" : "Current login only")
        print("\(lifetime) · Click the clock for details or run tools/bar.sh stop")
    }
}
