import AppKit
import Foundation
import HalcyonAppearance
import NativeBar
import SuiteModel
import SystemMeters

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
func expect(_ flag: @autoclosure () throws -> Bool, _ message: String) throws {
    guard try flag() else { throw Failure(message) }
}
func refusal(_ check: () throws -> Void) throws {
    do { try check() } catch { return }
    throw Failure("missing refusal")
}

@main @MainActor
enum Checks {
    static func main() {
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            if args.count == 2, args[0] == "--panel-fixture" {
                try panelChild(args[1])
                return
            }
            // The Foundation argument domain overrides persistent values in
            // this process only. Never write the owner's preference in tests.
            if args.count == 3, args[0] == "--read-theme", args[1] == "-theme" {
                print(DesktopTheme.selected.rawValue)
                return
            }
            if args.count == 2, args[0] == "--theme-sender" {
                try sendChoices(args[1])
                return
            }
            if args == ["--theme-sync"] {
                try themeDelivery()
                return
            }
            if args == ["--memory-workload"] {
                try memoryWorkload()
                return
            }
            if args == ["--live-memory-cost"] {
                try scanCost()
                return
            }
            if args.count == 2, args[0] == "--memory-images" {
                try memoryImage(URL(fileURLWithPath: args[1], isDirectory: true))
                return
            }
            if args.count == 2, args[0] == "--render" {
                try render(to: URL(fileURLWithPath: args[1], isDirectory: true))
                return
            }
            guard args.isEmpty else { throw Failure("unknown fixture mode") }
            try nativeRail()
            try labels()
            try hardware()
            try processes()
            try layout()
            try timing()
            try supervision()
        } catch {
            FileHandle.standardError.write(Data("FAIL · \(error)\n".utf8))
            exit(1)
        }
    }

    static let laptop = DisplayFrame(id: 55, bounds: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                     scale: 2, notch: Cutout(left: 656, right: 858))
    static let external = DisplayFrame(id: 7, bounds: CGRect(x: -1048, y: 982, width: 2560, height: 1440),
                                       scale: 1, notch: nil)
    // The fixture desk: 4 selected, 12 visible on the second display.
    static func page(_ first: Int) -> Bank {
        Bank.page(Array(first..<first + 10), selected: 4, visible: [4, 12],
                  occupied: [1, 2, 6, 9, 13, 16, 17, 19], fresh: true)
    }

    static var clip: ClipState {
        var state = ClipState(limit: 30)
        (state.held, state.bytes, state.width, state.height) = (31, 14_200_000, 2560, 1440)
        return state
    }

    static func sample(maximum: Bool = false) -> [Module: Value] {
        [.cpu: .cpu(maximum ? 100 : 18),
         .memory: .memory(MemoryUse(freePercent: maximum ? 0 : 43, physicalBytes: 16 << 30)),
         .gpu: .gpu(maximum ? 100 : 32),
         .disk: .disk(StartupDisk(capacity: 1000, available: maximum ? 0 : 452, blockSize: 1_000_000_000)),
         .volume: .volume(Output(device: 11, percent: maximum ? 100 : 38, muted: false, canMute: true, canAdjust: true)),
         .network: .network(maximum ? .offline : .wifi),
         .vpn: .vpn(.online), .clip: .clip(clip), .sleep: .sleep(disabled: true),
         .battery: .battery(Battery(current: maximum ? 100 : 80, maximum: 100, supply: .adapter,
                                    charging: false, watts: maximum ? 140 : 90)),
         .clock: .clock(Date(timeIntervalSince1970: 1_766_073_720), zone: .gmt)]
    }
    static func labels() throws {
        try expect(Value.gpu(74).color == Ink.peach && Value.gpu(75).color == Ink.yellow &&
                   Value.gpu(90).color == Ink.red && !Value.gpu(101).available, "GPU thresholds")
        try expect(Value.network(.offline).color == Ink.red && Value.network(.ethernet).text == "ETH", "link")
        try expect(Value.sleep(disabled: nil).target == nil, "unknown power allowed toggle")
        try expect(Value.sleep(disabled: true).text == "☀" && Value.sleep(disabled: false).text == "☾", "sleep policy")
        var paused = clip
        paused.paused = true
        try expect(Value.clip(nil).text == "○" && Value.clip(clip).text == "◉" && Value.clip(paused).text == "◎" &&
                   Value.clip(clip).hint == "Clipping is on · 30 of 30 s ready  ·  14 MB  ·  2560 × 1440 · Click for controls" &&
                   [nil, clip, paused].allSatisfy { Value.clip($0).target == .clip }, "clipping state")
        for (json, expected) in [
            (#"{"BackendState":"Running","ExitNodeStatus":{"Online":true}}"#, ExitState.online),
            (#"{"BackendState":"Running","ExitNodeStatus":{"Online":false}}"#, .absent),
            (#"{"BackendState":"Running","Peer":{"Online":true}}"#, .absent),
            (#"{"BackendState":"Starting","ExitNodeStatus":{"Online":true}}"#, .starting),
            (#"{"BackendState":"Running","ExitNodeStatus":{"Online":"true"}}"#, .unknown),
            ("{}", .unknown), ("[", .unknown)] {
            let state = ExitState(Data(json.utf8))
            try expect(state == expected && (Value.vpn(state).color == Ink.green) == (expected == .online), "exit readback")
        }
        var model = Metrics()
        for (key, value) in sample() { model.set(key, value, at: 5) }
        model.set(.cpu, .cpu(90), at: 4)
        try expect(model.read(at: 6)[.cpu]?.text == "CPU 18%", "late reading")
        try expect(model.read(at: .max).values.allSatisfy { !$0.available }, "stale signal")
        print("PASS · eleven meters, mute and exit status, power semantics, expiry and delayed observations")
    }
}
