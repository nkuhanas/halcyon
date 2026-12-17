import AppKit
import ClipboardServices
import MachineServices
import SuiteLink
import SuiteModel

extension ServiceChecks {
    private static func measure(_ name: String, n: Int, run: (Int) throws -> Int) throws {
        var times: [UInt64] = []
        times.reserveCapacity(n)
        for i in 0..<(n + 24) {
            let start = PacketIO.now
            let result = try run(i)
            let elapsed = PacketIO.now - start
            try check(result > 0, name)
            if i >= 24 { times.append(elapsed) }
        }
        times.sort()
        func percentile(_ p: Int) -> UInt64 { times[(n * p + 99) / 100 - 1] }
        let row: [String: Any] = ["operation": name, "unit": "ns", "warmup": 24, "n": n,
                                  "median": percentile(50), "p95": percentile(95),
                                  "p99": percentile(99), "max": percentile(100)]
        let data = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
        print(String(decoding: data, as: UTF8.self))
    }

    /// Standalone qualification only. Observe the item count before
    /// destroying the private board. Never signal the keyboard service.
    static func privateFiles() throws {
        let data = try Board.readPaths(STDIN_FILENO)
        guard let paths = Board.paths(data) else { throw ServiceFailure(reason: "test paths") }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        guard let change = Board.publish(.files(paths), to: board, local: false),
              board.changeCount == change, let count = board.pasteboardItems?.count else {
            throw ServiceFailure(reason: "private copy")
        }
        print(count)
    }

    static func benchmark() throws {
        var policy = AssertionPolicy()
        let driver = FakePower()
        var raw = PowerReading()
        raw.disabled = true
        try measure("two-assertion-policy", n: 5_000) { i in
            let state = policy.reconcile(raw, hold: nil, at: UInt64(i), using: driver)
            return state.systemHeld && state.displayHeld && state.attempts == 2 ? 1 : 0
        }
        policy.finish(using: driver)
        let fake = Data(#"{"BackendState":"Running","ExitNodeStatus":{"Online":true,"ID":"node"}}"#.utf8)
        try measure("tunnel-projection", n: 2_000) { _ in
            TunnelSample(fake).state == .exitOnline ? 1 : 0
        }
        var history = ClipboardHistory()
        let text = String(repeating: "a", count: 1_024)
        try measure("history-insert-project", n: 1_000) { i in
            history.insert(.text(text + String(i)), at: UInt64(i))
            return history.previews.count == min(24, i + 1) ? 1 : 0
        }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let group = Clip.files((1...8).map { "/tmp/synthetic file \($0) λ.txt" })
        try measure("eight-private-file-urls", n: 200) { _ in
            autoreleasepool {
                guard let change = Board.publish(group, to: board, local: true) else { return 0 }
                return Board.read(board, change: change) == group ? 1 : 0
            }
        }
        try pair(timeout: 12_000_000_000) { first, second in
            let reply = MachineReading()
            try measure("socketpair-status", n: 1_000) { _ in
                try first.write(MachineAction.status)
                guard try second.read(MachineAction.self) == .status else { return 0 }
                try second.write(reply)
                return try first.read(MachineReading.self) == reply ? 1 : 0
            }
        }
    }
}
