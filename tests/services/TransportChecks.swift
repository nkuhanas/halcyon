import BarSession
import Darwin
import Foundation
import SuiteLink
import SuiteModel

extension ServiceChecks {
    static func pair(timeout: UInt64 = 500_000_000, body: (PacketIO, PacketIO) throws -> Void) throws {
        var fds: [Int32] = [-1, -1]
        try check(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0, "test endpoints")
        defer { for fd in fds { close(fd) } }
        for fd in fds { try RailEndpoint.configure(fd) }
        let deadline = PacketIO.now + timeout
        try body(PacketIO(fds[0], deadline: deadline), PacketIO(fds[1], deadline: deadline))
    }

    static func checkTransport() throws {
        let id = UUID()
        let machine: [MachineAction] = [.refresh, .setLogin(plan: id, enabled: true), .launch(plan: id, index: 0),
            .restoreNetwork(plan: id), .keepAwake(.display, .hour), .endHold(id), .setSleepDisabled(expected: true)]
        for action in machine {
            try check(ServicePeer.settings.allows(action) && !ServicePeer.input.allows(action)
                      && !ServicePeer.bar.allows(action), "settings only")
        }
        for action in [ClipboardAction.history, .clear(generation: 0), .remember(true), .forget(id), .restore(id)] {
            try check(ServicePeer.settings.allows(action) && !ServicePeer.input.allows(action), "history separation")
        }
        // The launcher can search and restore, never change what is kept.
        try check(ServicePeer.bar.allows(.history) && ServicePeer.bar.allows(.restore(id)) && ServicePeer.bar.allows(ClipboardAction.status)
                  && ![ClipboardAction.clear(generation: 0), .remember(true), .forget(id), .files([])]
                      .contains(where: ServicePeer.bar.allows), "launcher clipboard")
        try check(ServicePeer.bar.allows(.copy("42")) && !ServicePeer.settings.allows(.copy("42"))
                  && !ServicePeer.input.allows(.copy("42")), "launcher copy")
        try check(ServicePeer.bar.allows(.launcher(open: true)) && !ServicePeer.settings.allows(.launcher(open: true))
                  && !ServicePeer.input.allows(.launcher(open: false)), "launcher focus")
        try check(!ServicePeer.bar.allows(.keyboardToggle), "launcher power")
        try check(ServicePeer.input.allows(.keyboardToggle) && !ServicePeer.settings.allows(.keyboardToggle),
                  "input only")
        try check(ServicePeer.input.allows(.files([])) && !ServicePeer.settings.allows(.files([])), "yank separation")
        try pair { a, b in
            for peer in [RailEndpoint.Peer.settings, .bar, .input] {
                try check((try? RailEndpoint.authenticate(b.fd, expecting: peer, sameSigner: true)) == nil,
                          "uninstalled client rejected")
            }
            let hello = Greeting(revision: "v1")
            try a.write(hello)
            let reply = try b.read(Greeting.self)
            try check(hello.accepts(reply, current: "v1", deadline: b.deadline), "accepted echo")
            try check(!hello.accepts(reply, current: "v2", deadline: b.deadline), "stale profile")
            try check(!hello.accepts(reply, current: "v1", deadline: PacketIO.now), "deadline")
            try check(!Greeting(revision: "v1").accepts(reply, current: "v1", deadline: b.deadline), "replay")
            try b.write(ClipboardAction.files(["/fake/茶 ☕", "/fake/β"]))
            guard case .files(let paths) = try a.read(ClipboardAction.self), paths.count == 2
            else { throw ServiceFailure(reason: "delivery") }
        }
        for bytes: [UInt8] in [[0], [0,0,0,0], [0,2,0,1], [255,255,255,255], [0,0,0,9,1,2], [0,0,0,1,123]] {
            try pair { a, b in
                try check(bytes.withUnsafeBytes { Darwin.write(a.fd, $0.baseAddress, $0.count) } == bytes.count,
                          "fragment")
                shutdown(a.fd, SHUT_WR)
                try check((try? b.read(Greeting.self)) == nil, "malformed and cut frames")
            }
        }
        try pair(timeout: 10_000_000) { a, b in
            do {
                _ = try a.read(String.self)
                throw ServiceFailure(reason: "stalled client")
            } catch LocalFailure.timeout {}
            do {
                try b.write("late")
                throw ServiceFailure(reason: "late payload")
            } catch LocalFailure.timeout {}
        }
        try pair(timeout: 20_000_000) { a, _ in
            do {
                try a.write(String(repeating: "a", count: PacketIO.limit))
                throw ServiceFailure(reason: "large message")
            } catch LocalFailure.protocolError {}
            do {
                while true { try a.write(String(repeating: "b", count: 4096)) }
            } catch LocalFailure.timeout {}
        }
        print("PASS · peer roles, challenge, epoch, stale profile, fragments, pressure, bounds and timeout")
    }
}
