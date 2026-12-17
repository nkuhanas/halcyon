import Darwin
import Foundation
import KeyboardPolicy

/// A simulated overflow or a dropped hardware device must not strand a layer.
func checkBounds() throws {
    var keyboard = try Keyboard(compiled())
    for number in 0..<64 {
        require(keyboard.input(.caps, .down, source: UInt64(number), flags: []) == .consume, "sender hold")
    }
    require(keyboard.input(.caps, .down, source: 64, flags: []) == .bypass && keyboard.heldCount == 0,
            "bounded state fail-open")
    var many = try Keyboard(compiled())
    let target = key("7")
    for _ in 0..<500 {
        _ = many.input(.caps, .down, source: 1, flags: [])
        _ = many.input(.caps, .down, source: 2, flags: [])
        many.detach(1)
        require(many.input(target, .down, source: 2, flags: []) == .invoke(.desktop("workspace.17")), "other sender")
        many.reset()
        require(many.input(target, .down, source: 2, flags: []) == .forward([]), "missing release")
        require(many.heldCount == 0, "reset")
    }
}

func benchmark(_ plan: KeyPlan, target: PhysicalKey) throws {
    var keyboard = Keyboard(plan)
    var writes = 0
    var samples: [UInt64] = []
    samples.reserveCapacity(10_000)
    let ordinary = key("g")
    for run in -500..<10_000 {
        let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        for _ in 0..<10 {
            _ = keyboard.input(ordinary, .down, source: 1, flags: [])
            _ = keyboard.input(ordinary, .up, source: 1, flags: [])
            _ = keyboard.input(.caps, .down, source: 1, flags: [])
            if case .invoke(.desktop) = keyboard.input(target, .down, source: 1, flags: []) { writes += 1 }
            require(keyboard.input(target, .repeated, source: 1, flags: []) == .consume, "duplicate")
            _ = keyboard.input(target, .up, source: 1, flags: [])
            _ = keyboard.input(.caps, .up, source: 1, flags: [])
        }
        if run >= 0 { samples.append(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) }
    }
    require(writes == 105_000 && keyboard.heldCount == 0, "one action per press")
    samples.sort()
    let values: [String: UInt64] = [
        "samples": UInt64(samples.count), "batchEvents": 70, "warmupBatches": 500,
        "p50BatchNS": samples[4999], "p95BatchNS": samples[9499], "p99BatchNS": samples[9899],
        "maxBatchNS": samples[9999], "elapsedNS": samples.reduce(0,+)
    ]
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    print(String(decoding: try encoder.encode(values), as: UTF8.self))
}
