import AppKit
import Foundation
import HalcyonAppearance
import NativeBar
import SystemMeters
import WorkspaceReports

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
            try banks()
            try nativeRail()
            try watcher()
            try labels()
            try hardware()
            try continuity()
            try processes()
            try layout()
            try presentation()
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
    static func report(folded: Bool = false, current: Int = 4, occupancy: String? = " 1 2 2 6 9 13 16 17 19 \n",
                       placementAge: UInt64 = 0, countsAge: UInt64 = 0, alter: (String) -> String = { $0 }) -> Publication {
        var tsv = ""
        for i in (1...20).reversed() {
            let focused = i == current
            let visible = focused || (!folded && i == (current > 10 ? 4 : 12))
            tsv += "\(i)\t\(i <= 10 || folded ? 1 : 2)\t\(visible)\t\(focused)\n"
        }
        return Publication(Publication.File(Data(alter(tsv).utf8), age: placementAge),
                           counts: occupancy.map { Publication.File(Data($0.utf8), age: countsAge) })
    }
    static func banks() throws {
        let two = try Banks(report(), displays: [55, 7])
        let a = two.bank(55, elapsed: 0), b = two.bank(7, elapsed: 0)
        try expect(a.slots.map(\.number) == Array(1...10) && b.slots.map(\.number) == Array(11...20), "reordered banks")
        try expect(a.slots[3].style == .focused && b.slots[1].style == .visible, "visibility collapsed")
        try expect(a.slots[1].style == .occupied && a.slots[2].style == .empty, "repeated report labels")
        for n in 1...20 {
            let folded = try Banks(report(folded: true, current: n), displays: [7])
            let active = folded.bank(7, elapsed: 0)
            try expect(active.slots.count == 10 && active.slots.first(where: { $0.style == .focused })?.number == n,
                       "folded navigation")
            try expect(!folded.bank(55, elapsed: 0).canNavigate, "disconnected controls")
        }
        let hidden = report(folded: true) {
            $0.replacingOccurrences(of: "\ttrue\ttrue", with: "\tfalse\tfalse") + "solo9\t1\ttrue\ttrue\n"
        }
        let internalBank = try Banks(hidden, displays: [9]).bank(9, elapsed: 0)
        try expect(internalBank.slots.first?.number == 1 && !internalBank.slots.contains { $0.style == .focused },
                   "internal workspace claimed owner focus")
        for counts in [nil, "bad", " 0 \n", " 02 \n", " 21 \n"] as [String?] {
            let value = try Banks(report(occupancy: counts), displays: [1, 2]).bank(1, elapsed: 1)
            try expect(value.canNavigate && value.slots[0].style == .unknown && value.slots[3].style == .focused,
                       "missing count erased assignment or became zero")
        }
        let aged = try Banks(report(countsAge: Banks.lifetime - 1), displays: [1, 2])
        try expect(aged.bank(1, elapsed: 1).slots[0].style == .unknown, "expired count remained valid")
        let old = two.bank(55, elapsed: Banks.lifetime)
        try expect(!old.canNavigate && old.slots.allSatisfy { $0.style == .stale }, "expired controls")
        try refusal { _ = try Banks(report(placementAge: Banks.lifetime), displays: [1, 2]) }
        for ids in [[0, 1], [7, 7], [], [7]] as [[UInt32]] {
            try refusal { _ = try Banks(report(), displays: ids) }
        }
        for bad in ["1\t1\tfalse\tfalse\n", "X\t1\ttrue\tfalse\n", "X\t1\tfalse\ttrue\n",
                    "bad\t8\tfalse\tfalse\n", "bad\t0\tfalse\tfalse\n", "opaque\n"] {
            try refusal { _ = try Banks(report { $0 + bad }, displays: [1, 2]) }
        }
        try refusal { _ = try Banks(report { $0.replacingOccurrences(of: "20\t2", with: "20\t1") }, displays: [1, 2]) }
        try refusal { _ = try Banks(report { String($0.dropFirst(17)) }, displays: [1, 2]) }
        print("PASS · both banks, folded navigation, internal fallback, screen order, missing, malformed and stale reports")
    }

    static func sample(maximum: Bool = false) -> [Module: Value] {
        [.cpu: .cpu(maximum ? 100 : 18),
         .memory: .memory(MemoryUse(freePercent: maximum ? 0 : 43, physicalBytes: 16 << 30)),
         .gpu: .gpu(maximum ? 100 : 32),
         .disk: .disk(StartupDisk(capacity: 1000, available: maximum ? 0 : 452, blockSize: 1_000_000_000)),
         .volume: .volume(Output(device: 11, percent: maximum ? 100 : 38, muted: false, canMute: true, canAdjust: true)),
         .network: .network(maximum ? .offline : .wifi),
         .vpn: .vpn(.online), .sleep: .sleep(disabled: true),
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
        print("PASS · ten meters, mute and exit status, power semantics, expiry and delayed observations")
    }
}
