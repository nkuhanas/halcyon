import AppKit
import DesktopProfile
import HalcyonEvents
import KeyboardPolicy
import PointerPolicy

@MainActor package enum KeyboardEntry {
    private static func output(_ item: some Encodable) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        print(String(decoding: try encoder.encode(item), as: UTF8.self))
    }

    package static func assess() -> Bool { KeyFilter.preflight() }

    /// This CLI can install a checked layout and signal a running service.
    /// No production argument takes a key, command, window or arbitrary PID.
    package static func run(_ argument: String) throws {
        _ = umask(0o077)
        let store = PointerStore.installed
        if argument == "--key-guardian" { try Guardian.run(); return }
        if argument == "--keyboard-status" {
            guard let report = store.keyboardStatus() else { exit(3) }
            try output(report)
            return
        }
        let snapshot = try ProfileSnapshot.current()
        let profile = snapshot.profile
        let routes = profile.routes
        switch argument {
        case "--keyboard-check", "--keyboard-install":
            let data = FileHandle.standardInput.readData(ofLength: KeyboardMap.byteLimit + 1)
            let candidate = try KeyboardPreferences(data, profile: profile.id, routes: routes)
            if argument == "--keyboard-install" {
                _ = try store.installKeyboard(data, id: profile.id, routes: routes)
                EventSignal(.keyPreferences).publish()
            }
            try output(["positions": candidate.current.positions])
        case "--keyboard-enable", "--keyboard-bypass":
            let enable = argument == "--keyboard-enable"
            if enable {
                guard store.status() != nil,
                      try store.keyboard(profile.id, routes: routes) != nil else { throw KeyIssue.profile }
            }
            try store.enrollKeyboard(profile.id, routes: routes, enabled: enable)
            EventSignal(.keyPreferences).publish()
        case "--stream-start", "--stream-end":
            let starting = argument != "--stream-end"
            if starting {
                guard snapshot.keyboardEnrolled, let state = store.keyboardStatus(),
                      state.profile == snapshot.revision, state.mode == .ready else { exit(3) }
            }
            let owner = StreamOwner(parent: getppid())
            try store.stream(owner, active: starting)
            EventSignal(.inputOwnership).publish()
            // Launching a stream must wait for the actual owner to consume
            // the request. Never silently stream under the desktop bindings.
            if starting {
                for _ in 0..<50 {
                    if let status = store.keyboardStatus(), status.mode == .ready,
                       status.profile == snapshot.revision, status.stream && status.remote,
                       status.streamTicket == owner.ticket { return }
                    usleep(20_000)
                }
                try? store.stream(owner, active: false)
                EventSignal(.inputOwnership).publish()
                throw KeyIssue.action
            }
        case "--keyboard-inspect":
            let devices = try store.keyboard(profile.id, routes: routes)?.defaults.devices ?? []
            let board = try HIDKeyboards(allowed: Dictionary(uniqueKeysWithValues: devices.map { ($0.id, $0.sent) }))
            let occupied = board.list.filter { (try? board.mapping($0).isEmpty) != true }
            // Any map other than Halcyon's exact pair belongs to another app and blocks arming.
            let foreign = occupied.filter { (try? board.mapping($0)) != $0.mapping }
            try output(["eligible":board.list.count, "external":board.list.filter { !$0.integrated }.count,
                        "occupied":occupied.count, "foreign":foreign.count,
                        "enabled":snapshot.keyboardEnrolled ? 1 : 0])
        default: exit(64)
        }
    }
}
