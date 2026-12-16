import BarHardware
import Foundation

extension Checks {
    static func continuity() throws {
        let first = Awake.Birth(73, 20)
        let replacement = Awake.Birth(73, 29)
        let valid = """
        {
            "Program" = "/usr/bin/caffeinate";
            "Label" = "io.nightstand.sleep-display";
            "ProgramArguments" = (
                "/usr/bin/caffeinate";
                "-di";
            );
            "PID" = 73;
        };
        """
        func inspect(_ text: String) -> Awake.Job {
            Awake.parse(Data(text.utf8)) { $0 == 73 ? first : nil }
        }
        try expect(inspect("") == .absent && inspect(valid) == .running(first), "bound label")
        try expect(inspect(valid.replacingOccurrences(of: "\"PID\" = 73;", with: "")) == .exited, "tombstone")
        for text in ["garbage", valid + "\n\"PID\" = 73;", valid.replacingOccurrences(of: "-di", with: "-d"),
                     valid.replacingOccurrences(of: "73", with: "74"),
                     valid.replacingOccurrences(of: "nightstand", with: "other")] {
            try expect(inspect(text) == .unknown, "unrecognized assertion job")
        }
        var now: UInt64 = 0
        var counter = 0
        var changes: [Bool] = []
        var actual: Awake.Job = .unknown
        var owner: Awake.Birth? = first
        var simulateDrop = false
        var monitor = Awake()
        func run(_ desired: Bool?, _ expected: Awake.State) throws {
            monitor.check(disabled: desired, at: now, lookup: { counter += 1; return actual },
                          holding: { $0 == owner }, repair: { target in
                              changes.append(target)
                              if !simulateDrop { actual = target ? .running(replacement) : .absent }
                              return true
                          })
            try expect(monitor.state == expected, "assertion policy \(monitor.state) != \(expected)")
            now += 5_000_000_000
        }
        try run(nil, .unconfirmed)
        try run(true, .unconfirmed)
        actual = .running(first)
        try run(true, .held)
        for _ in 0..<10 { try run(true, .held) }
        try expect(counter == 2 && changes.isEmpty, "unnecessary launches during healthy polling")
        owner = replacement
        actual = .exited
        try run(true, .held)
        try expect(changes == [true], "did not rediscover replaced PID")
        actual = .absent
        owner = nil
        try run(true, .unconfirmed)
        try expect(changes == [true], "unbounded retry")
        now += 10_000_000_000
        simulateDrop = true
        try run(true, .unconfirmed)
        try expect(changes == [true, true], "transport success was confused with repair")
        try run(false, .normal)
        now += 60_000_000_000
        simulateDrop = false
        actual = .running(replacement)
        try run(false, .normal)
        try expect(changes == [true, true, false] && monitor.attempts == 3, "wrong assertion operation")
        print("PASS · awake checks, no steady helper loop, no repair on unknown data, failed repair and PID reuse")
    }
}
