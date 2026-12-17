import Foundation
import KeyboardLink

func checkWire() throws {
    let seat = CommandSeat(profile: String(repeating: "a", count: 64))
    var fence = CommandFence(seat)
    let allowed: Set<String> = ["workspace.7", "send.7", "window.close"]
    func verify(_ sequence: UInt64, _ route: String, _ result: CommandFence.Decision,
                on epoch: CommandSeat? = nil, front: Int32 = 44, now: UInt64 = 400) throws {
        let request = OwnerCommand(epoch ?? seat, sequence: sequence, sent: 300, route: route, foreground: 44)
        let encoded = try JSONEncoder().encode(request)
        let decoded = try JSONDecoder().decode(OwnerCommand.self, from: encoded)
        require(fence.check(decoded, allowed: allowed, now: now, foreground: front) == result, "command fence \(sequence)")
    }
    try verify(1, "send.7", .accept)
    try verify(2, "workspace.7", .accept, front: 99)
    try verify(2, "workspace.7", .close)
    try verify(3, "window.close", .refuse, front: 98)
    try verify(4, "window.close", .refuse, now: 150_000_300)
    try verify(5, "workspace.7", .refuse, now: 299)
    try verify(6, "workspace.23", .refuse)
    try verify(7, "/bin/sh", .refuse)
    try verify(9, "workspace.7", .close)
    try verify(8, "workspace.7", .close, on: CommandSeat(profile: seat.profile))
    require(fence.last == 7, "no admission on replay or gaps")
    print("PASS · typed desktop requests, foreground, TTL, route, incarnation and monotonic sequence")
}
