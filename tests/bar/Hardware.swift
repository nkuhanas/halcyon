import BarHardware
import Foundation
import NativeBar

extension Checks {
    static func hardware() throws {
        let active = Set(["en0", "en8"])
        for (primary, order, expected) in [("utun3", ["en8", "en0"], Carrier.ethernet),
                                           ("en0", ["en8", "en0"], .wifi),
                                           ("utun1", ["utun1", "en0"], .wifi)] {
            try expect(Hardware.classify(primary: primary, order: order, active: active, wireless: ["en0"]) == expected,
                       "physical carrier")
        }
        try expect(Hardware.classify(primary: "utun3", order: ["utun3"], active: ["utun3"], wireless: []) == .offline,
                   "tunnel reported as physical route")
        func output(_ percent: Int, _ active: Bool = true) -> Output {
            Output(device: 12, percent: percent, muted: false, canMute: active, canAdjust: active)
        }
        for (initial, steps, expected) in [(0, -1, 0), (99, 1, 100), (100, -1, 98), (32, 3, 38), (33, -2, 29)] {
            try expect(Audio.propose(.steps(steps), on: 12, current: output(initial)) == .percent(expected),
                       "volume step or saturation")
        }
        try expect(Audio.propose(.toggle, on: 12, current: output(20)) == .mute(true), "mute")
        for edit in [Audio.Edit.toggle, .steps(1)] {
            try expect(Audio.propose(edit, on: 12, current: nil) == nil, "missing output")
            try expect(Audio.propose(edit, on: 12, current: output(30, false)) == nil, "fixed output")
            try expect(Audio.propose(edit, on: 17, current: output(20)) == nil, "wrong device")
        }
        try expect(Audio.propose(.steps(.max), on: 12, current: output(20)) == nil, "unbounded delta")
        for n in 0...21 {
            let args = Clients.Request.navigate(n).arguments
            try expect(args == ((1...20).contains(n) ? ["focus-workspace.sh", String(n)] : nil), "navigation vector")
        }
        try expect(Clients.Request.toggleSleep(disabled: true).arguments == ["sleep-mode.sh", "toggle"], "toggle")
        print("PASS · physical route under VPN, 2-point steps, device change, fixed audio and owner-only command vectors")
    }
}
