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

    private static func required(_ map: KeyboardMap) -> [KeyHelper] {
        let actions = Set(map.rules.map(\.emit))
        var result: [KeyHelper] = []
        if actions.contains("confirmRestart") { result.append(.restart) }
        if actions.contains("pasteFiles") { result += [.picker, .row] }
        return result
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
        let routes = Set(profile.bindings.values)
        switch argument {
        case "--keyboard-check", "--keyboard-install":
            let data = FileHandle.standardInput.readData(ofLength: KeyboardMap.byteLimit + 1)
            let candidate = try KeyboardPreferences(data, profile: profile.id, routes: routes)
            let hooks = required(candidate.current)
            if argument == "--keyboard-install" {
                for hook in hooks { _ = try hook.location(in: store) }
                _ = try store.installKeyboard(data, id: profile.id, routes: routes)
                EventSignal(.keyPreferences).publish()
            }
            try output(Dictionary(uniqueKeysWithValues: hooks.map { ($0.rawValue, $0.digest) }))
        case "--keyboard-enable", "--keyboard-bypass":
            let enable = argument == "--keyboard-enable"
            if enable {
                guard !Incumbent.active(), store.status() != nil,
                      let prefs = try store.keyboard(profile.id, routes: routes) else { throw KeyIssue.profile }
                for hook in required(prefs.current) { _ = try hook.location(in: store) }
            }
            try store.enrollKeyboard(profile.id, routes: routes, enabled: enable)
            EventSignal(.keyPreferences).publish()
        case "--stream-start", "--stream-end", "--arm-files":
            let starting = argument != "--stream-end"
            if starting {
                guard snapshot.keyboardEnrolled, let state = store.keyboardStatus(),
                      state.profile == snapshot.revision, state.mode == .ready else { exit(3) }
            }
            if argument == "--arm-files" {
                try store.armSelection(change: NSPasteboard.general.changeCount)
                EventSignal(.fileSelection).publish()
                return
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
            let ids = try store.keyboard(profile.id, routes: routes)?.defaults.devices.map(\.id) ?? []
            let board = try HIDKeyboards(allowed: Set(ids))
            let occupied = board.list.filter { (try? board.mapping($0).isEmpty) != true }
            try output(["eligible":board.list.count, "external":board.list.filter { !$0.integrated }.count,
                        "occupied":occupied.count, "incumbent":Incumbent.active() ? 1 : 0,
                        "enabled":snapshot.keyboardEnrolled ? 1 : 0])
        default: exit(64)
        }
    }
}
