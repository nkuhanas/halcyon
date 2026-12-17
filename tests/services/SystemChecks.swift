import DesktopProfile
import Foundation
import MachineServices
import SuiteModel

extension ServiceChecks {
    static let example = #"""
    {"version":1,"profile":"test","apps":[{"label":"Photo editor","bundle":"org.example.photo","hidden":true}],
     "network":{"exitNode":"fixture.example.invalid","acceptRoutes":true,"allowLAN":false}}
    """#

    static func checkSystem() throws {
        let plan = try SystemPlan.decode(Data(example.utf8))
        guard let network = plan.network else { throw ServiceFailure(reason: "missing network") }
        for (from, to) in [("org.example.photo", "/path/to/script"), ("org.example.photo", "io.halcyon.wm"),
                           ("fixture.example.invalid", "--reset"), ("fixture.example.invalid", "evil;cmd"),
                           ("fixture.example.invalid", "example..test"),
                           (#""version":1"#, #""version":2"#), (#""hidden":true"#, #""hidden":true,"args":[] "#)] {
            let encoded = Data(example.replacingOccurrences(of: from, with: to).utf8)
            try check((try? SystemPlan.decode(encoded)) == nil, "invalid system field")
        }
        let session = "11111111-2222-3333-4444-555555555555-1"
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: tmp) }
        let root = tmp.path + "/"
        try check(LoginClaim.claim(root: root, session: session, skip: session) == .skipped, "install suppression")
        try check(LoginClaim.claim(root: root, session: "bad", skip: "") == .blocked, "invalid login")
        try check(LoginClaim.claim(root: root, session: session, skip: "") == .acquired, "first login")
        try check(LoginClaim.claim(root: root, session: session, skip: "") == .skipped, "restart")
        let next = session + "2"
        try FileManager.default.createSymbolicLink(atPath: root + "halcyon-login-" + next, withDestinationPath: tmp.path)
        try check(LoginClaim.claim(root: root, session: next, skip: "") == .blocked, "unsafe marker")
        try check(LoginClaim.claim(root: root, session: session + "3", skip: "") == .acquired, "new login")

        let online = #"{"BackendState":"Running","ExitNodeStatus":{"Online":true,"ID":"A"},"Peer":{"one":{"DNSName":"fixture.example.invalid.","ExitNode":true,"ID":"A"}}}"#
        let wrong = online.replacingOccurrences(of: "fixture.", with: "other.")
        let missing = #"{"BackendState":"Running","ExitNodeStatus":{"Online":true,"ID":"A"}}"#
        func parse(_ raw: String) -> TunnelSample { TunnelSample(Data(raw.utf8), expected: network.exitNode) }
        try check(parse(online).matches == true && parse(wrong).matches == false && parse(missing).matches == nil,
                  "identity separate from exit online")
        try check(parse(missing).state == .exitOnline && parse("bad").state == .unknown, "independent reachability")
        var attempts = 0, reads = 0, waits = 0
        let result = NetworkRefresh.run(network, attempts: 4, current: { true }, ready: { waits > 0 },
            connect: { args in
                attempts += 1
                try check(args == ["up", "--accept-routes=true", "--exit-node=fixture.example.invalid",
                                   "--exit-node-allow-lan-access=false"], "closed arguments")
            }, read: { reads += 1; return parse(reads == 1 ? missing : online) }, pause: { waits += 1 })
        try check(result.0 == .confirmed && reads == 2 && waits == 2 && attempts == 1, "single restore")
        for evidence in [wrong, missing, "invalid"] {
            let result = NetworkRefresh.run(network, attempts: 30, current: { true }, ready: { true },
                connect: { _ in attempts += 1 }, read: { parse(evidence) }, pause: {})
            try check(result.0 == .unconfirmed, "command success is not verification")
        }
        let interrupted = NetworkRefresh.run(network, attempts: 30, current: { false }, ready: { true },
            connect: { _ in attempts += 1 }, read: { parse(online) }, pause: {})
        try check(interrupted.0 == .changed && attempts == 4, "no retry or late dispatch")
        let error = NetworkRefresh.run(network, attempts: 30, current: { true }, ready: { true },
            connect: { _ in attempts += 1; throw ServiceFailure(reason: "lost after dispatch") },
            read: { parse(online) }, pause: {})
        try check(error.0 == .unconfirmed && attempts == 5, "never replay an uncertain command")
        try check(!TunnelSample(nil).readyToConnect && parse(online).readyToConnect, "service readiness")
        print("PASS · profile data only, login suppression, stale marker, restart, bounded native network recovery")
    }
}
