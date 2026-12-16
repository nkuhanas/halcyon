import AppKit
import BarChild
import BarHardware
import BarSession
import BarTrial
import Darwin
import Foundation

@main
enum Bar {
    static let usage = "Usage: tools/bar.sh start [1..1440 minutes] | status [--json] | stop"

    static func bridge() throws -> Presentation {
        try Presentation(client: SketchyBar(), profile: Profile.local())
    }

    @MainActor
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        signal(SIGCHLD, SIG_DFL)
        var args = Array(CommandLine.arguments.dropFirst())
        guard let command = args.first else { print(usage); exit(64) }
        args.removeFirst()
        do {
            switch command {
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
                try Panels.run(id: id)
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

    private static func supervise(_ id: UUID, _ minutes: Int) throws {
        guard Clients.installed, let previous = try? bridge() else { throw SessionError.incompatible }
        let session = Lease(id: id, minutes: minutes, now: BarChild.now)
        let supervisor = try Supervisor(files: SessionFiles.local(), previous: previous, lease: session)
        try supervisor.run(executable: executable(), arguments: ["_panels", id.uuidString]) {
            try Channel.send(Data("ready".utf8), to: STDOUT_FILENO)
        }
    }

    private static func stop() throws {
        let files = try SessionFiles.local()
        guard let record = try files.lease() else {
            print("Halcyon bar is already stopped. No changes made.")
            return
        }
        try files.requestStop(record.id)
        let end = BarChild.now + 12_000_000_000
        repeat {
            guard try files.lease()?.id == record.id else {
                print("Halcyon bar stopped. The original bar has control.")
                return
            }
            do {
                try Supervisor.recover(record.id, files: SessionFiles.local(), previous: bridge())
                print("Recovered the original bar and cleared the previous session.")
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
        let sketchyBarHidden: Bool?
        let continuity: Bool?
    }

    private static func status(json: Bool) throws {
        let files = try SessionFiles.local()
        let session = try files.lease()
        var running = false
        if session != nil {
            do { try files.claim() } catch SessionError.busy { running = true }
        }
        let previous = try? bridge().read()
        let now = BarChild.now
        let remaining = session?.end.map { $0 > now ? ($0 - now) / 1_000_000_000 : 0 }
        let age = session.map { now >= $0.checked ? (now - $0.checked) / 1_000_000_000 : UInt64.max }
        let health = session?.health
        let state: String
        if let session {
            if !running { state = "recoveryRequired" }
            else if session.phase == .active && (age ?? .max > 26 || previous?.handedOff != true) { state = "unconfirmed" }
            else { state = session.phase.rawValue }
        } else { state = "stopped" }
        if json {
            let report = Report(state: state, secondsLeft: remaining, checkedSecondsAgo: age,
                                sessionSeconds: session.map { ($0.checked &- $0.start) / 1_000_000_000 },
                                view: health, guardCPUUS: session?.supervisorCPUUS, guardBytes: session?.supervisorBytes,
                                guardChildCPUUS: session?.supervisorChildCPUUS,
                                guardInterruptWakeups: session?.supervisorInterruptWakeups,
                                sketchyBarHidden: previous?.hidden, continuity: previous?.handedOff)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            print(String(decoding: try encoder.encode(report), as: UTF8.self))
            return
        }
        if state == "stopped" {
            print("Halcyon bar is stopped.")
            if previous?.original == true { print("SketchyBar is visible with its original scheduling.") }
            return
        }
        guard state == "active", let health else {
            print("Halcyon bar · \(state). Use tools/bar.sh stop to restore the original bar.")
            return
        }
        print("Halcyon draws \(health.confirmed) of \(health.panels) bars · 34 pt · \(health.banks) workspace banks")
        print("SketchyBar is hidden. Its workspace and sleep callbacks remain enabled.")
        if !health.unavailable.isEmpty { print("Unavailable readings · " + health.unavailable.joined(separator: ", ")) }
        if health.freshCounts < health.banks { print("Some workspace counts are missing or stale.") }
        if health.controlFailures > 0 { print("Unconfirmed control requests · \(health.controlFailures)") }
        let lifetime = remaining.map { "Up to \(($0 + 59) / 60) min remaining" } ?? "Current login only"
        print("\(lifetime) · Click the clock for details or run tools/bar.sh stop")
    }
}
