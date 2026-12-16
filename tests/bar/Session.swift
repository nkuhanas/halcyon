import BarChild
import BarSession
import BarTrial
import Darwin
import Foundation

private final class FakeBar: BarExchange {
    var hidden = false
    var always = false
    var changed = false
    var missing = Set<String>()
    var failAt: Int?
    var ignoreAt: Int?
    var writes: [String] = []
    var unavailable = false

    func perform(_ request: BarRequest) throws -> Data {
        guard !unavailable else { throw BarError.timeout }
        let vectors = [
            ["--query", "bar", "--query", "sleep", "--query", "workspace.controller"],
            ["--query", "bar"], ["--query", "sleep"]
        ]
        guard let suffix = vectors.first(where: { request.arguments.suffix($0.count).elementsEqual($0) }),
              !suffix.contains(where: missing.contains) else { throw Failure("missing or unexpected item") }
        var args = request.arguments.dropLast(suffix.count)
        while let verb = args.popFirst(), let field = args.popFirst() {
            let key: String
            let position = writes.count + 1
            switch (verb, field) {
            case ("--bar", "hidden=on"), ("--bar", "hidden=off"):
                if ignoreAt != position { hidden = field == "hidden=on" }
                key = field
            case ("--set", "sleep"):
                guard let mode = args.popFirst(), ["updates=on", "updates=when_shown"].contains(mode)
                else { throw Failure("unexpected item change") }
                if ignoreAt != position { always = mode == "updates=on" }
                key = mode
            default: throw Failure("unexpected display write")
            }
            writes.append(key)
            if failAt == position { throw BarError.timeout }
        }
        let names = ["cpu", "memory", "gpu", "disk", "volume", "network", "vpn", "clock", "battery", "sleep",
                     "workspace.controller"] + (1...20).reversed().map { "workspace.\($0)" }
        let root = "/Users/test/.config/sketchybar"
        var replies = try JSONSerialization.data(withJSONObject: [
            "height": 34, "drawing": "on", "position": "top", "hidden": hidden ? "on" : "off", "items": names.filter { !missing.contains($0) }
        ] as [String: Any])
        if suffix == ["--query", "bar"] { return replies }
        for sleep in [true, false] {
            let script = sleep && changed ? "other" : root + "/plugins/" + (sleep ? "sleep.sh" : "workspaces.sh")
            let spec: [String: Any] = [
                "script": script, "updates": sleep && !always ? "when_shown" : "on", "update_freq": sleep ? 5 : 2,
                "update_mask": sleep ? 278536 : 655372,
                "click_script": sleep ? "/bin/bash \"\(root)/../scripts/sleep-mode.sh\" toggle" : "(null)"
            ]
            let row: [String: Any] = ["name": sleep ? "sleep" : "workspace.controller", "type": "item",
                                      "geometry": ["drawing": sleep ? "on" : "off"], "scripting": spec]
            let data = try JSONSerialization.data(withJSONObject: row)
            if suffix == ["--query", "sleep"] { return data }
            replies.append(data)
        }
        return replies
    }
    func view() throws -> Presentation {
        Presentation(client: self, profile: try Profile(home: "/Users/test", directory: "/tmp/private"))
    }
}

private final class Harness: Predecessor {
    let fake = FakeBar()
    var ownerStop: (() throws -> Void)?
    var restoreAttempts = 0
    var failures = 0
    func preflight() throws { try fake.view().preflight() }
    func withOriginalMeters(_ body: () throws -> Void) throws {
        try ownerStop?()
        try body()
    }
    func begin(_ claim: () throws -> Void) throws { try fake.view().begin(claim) }
    func retained() throws -> Bool { try fake.view().retained() }
    func restore() throws {
        restoreAttempts += 1
        if restoreAttempts <= failures { throw BarError.timeout }
        try fake.view().restore()
    }
}

extension Checks {
    static func panelChild(_ behavior: String) throws {
        guard isatty(STDIN_FILENO) == 0 else { throw Failure("fixture needs private descriptors") }
        if behavior == "noFrame" { return }
        var health = Health()
        health.panels = 2
        try Channel.report(Signal(.ready, health))
        var byte: UInt8 = 0
        guard read(STDIN_FILENO, &byte, 1) == 1 && byte == Instruction.present.rawValue else { return }
        if behavior == "handoffDeath" { _exit(7) }
        if behavior == "malformed" {
            try Channel.send(Data("junk\n".utf8), to: STDOUT_FILENO)
            return
        }
        health.draws = 2
        health.confirmed = behavior == "missing" ? 1 : 2
        try Channel.report(Signal(.painted, health))
        switch behavior {
        case "stall": usleep(5_000_000)
        case "crash": _exit(17)
        case "quit": try Channel.report(Signal(.leave))
        case "stop", "retry", "recover":
            while read(STDIN_FILENO, &byte, 1) == 1 && byte != Instruction.quit.rawValue {}
        default: return
        }
    }

    static func presentation() throws {
        var timing = Timing()
        timing.record(ns: 1_000_001)
        try expect(timing.worstUS == 1_001 && timing.p95US == nil, "timing precision or premature percentile")
        for i in 1...128 { timing.record(ns: UInt64(i * 1_000)) }
        try expect(timing.count == 129 && timing.p95US == 122 && timing.worstUS == 1_001, "timing window")
        for _ in 1...128 { timing.record(ns: 1) }
        try expect(timing.p95US == 1 && timing.worstUS == 1_001, "timing window eviction")
        let bar = FakeBar()
        let bridge = try bar.view()
        var claims = 0
        bar.changed = true
        try refusal { try bridge.begin { claims += 1 } }
        bar.changed = false
        bar.hidden = true
        try refusal { try bridge.begin { claims += 1 } }
        bar.hidden = false
        try expect(claims == 0 && bar.writes.isEmpty, "claimed a hidden or incompatible bar")
        try bridge.begin { claims += 1 }
        try expect(try bridge.read().handedOff && claims == 1, "not handed off")
        try bridge.restore()
        try bridge.restore()
        try expect(try bridge.read().original && bar.writes == [
            "updates=on", "hidden=on", "hidden=off", "updates=when_shown"
        ], "non-idempotent or premature handback")
        for i in 1...4 {
            for ignore in [true, false] {
                let peer = FakeBar(), view = try peer.view()
                if ignore { peer.ignoreAt = i } else { peer.failAt = i }
                if i < 3 {
                    try refusal { try view.begin {} }
                } else {
                    try view.begin {}
                    try refusal { try view.restore() }
                    try view.restore()
                }
                try expect(try view.read().original, "interrupted update at \(i)")
            }
        }
        let changed = FakeBar(), view = try changed.view()
        try view.begin {}
        changed.changed = true
        try view.restore()
        try expect(!changed.hidden && changed.always && changed.writes.last == "hidden=off", "overwrote external change")
        for name in ["sleep", "workspace.controller"] {
            let vanishing = FakeBar(), bridge = try vanishing.view()
            try bridge.begin {}
            vanishing.missing.insert(name)
            try refusal { _ = try bridge.read() }
            try bridge.restore()
            try expect(!vanishing.hidden && vanishing.always == (name == "sleep"),
                       "rollback stranded on missing plugin or recreated deleted item")
        }
        print("PASS · visibility and sleep continuity, eight fault cuts, deleted plugins, independent restoration")
    }

    static func supervision() throws {
        signal(SIGPIPE, SIG_IGN)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path
        let modes = ["noFrame", "before", "handoffDeath", "malformed", "missing",
                     "stall", "crash", "quit", "stop", "retry", "recover"]
        for mode in modes {
            let previous = Harness()
            if mode == "retry" { previous.failures = 1 }
            if mode == "recover" { previous.failures = 3 }
            let lease = Lease(id: UUID(), minutes: 1, now: BarChild.now)
            let owner = try SessionFiles(under: root.path)
            if mode == "before" { previous.ownerStop = { try owner.requestStop(lease.id) } }
            var acknowledged = false
            var error: Error?
            do {
                let files = try SessionFiles(under: root.path)
                let monitor = Supervisor(files: files, previous: previous, lease: lease, unresponsive: 900_000_000)
                try monitor.run(executable: executable, arguments: ["--panel-fixture", mode]) {
                    acknowledged = true
                    try expect(try owner.lease()?.phase == .active, "did not publish active status")
                    try refusal { try owner.claim() }
                    try owner.requestStop(UUID())
                    try expect(try !owner.stopping(lease.id), "cross-session stop")
                    if ["stop", "retry", "recover"].contains(mode) { try owner.requestStop(lease.id) }
                }
            } catch let failure { error = failure }
            if ["noFrame", "before", "handoffDeath", "malformed", "missing"].contains(mode) {
                try expect(!acknowledged, "early acknowledgement \(mode)")
            } else { try expect(acknowledged, "missing acknowledgement \(mode): \(String(describing: error))") }
            if ["noFrame", "before"].contains(mode) {
                try expect(previous.fake.writes.isEmpty, "hid original too early")
            }
            if mode == "recover" {
                try expect(error as? SessionError == .recovery, "unverified recovery was reported as restored")
                try expect(try owner.lease()?.phase == .restoring, "lost recovery record")
                try Supervisor.recover(lease.id, files: owner, previous: previous)
            } else if ["stop", "retry", "quit", "before"].contains(mode) {
                try expect(error == nil, "clean exit failed for \(mode): \(String(describing: error))")
            } else { try expect(error != nil, "missed failure \(mode)") }
            try expect(try owner.lease() == nil && previous.fake.view().read().original,
                       "stranded owner or hidden original for \(mode)")
        }
        print("PASS · \(modes.count) real process lifecycles including crash, stall, explicit exit and failed handback")
    }
}
