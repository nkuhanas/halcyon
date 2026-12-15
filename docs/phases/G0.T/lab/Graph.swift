// Standalone synthetic resource store. Counts and order match graph.rs.
struct Scale {
    let windows, spaces, displays, agents, widgets, rate: Int
    static let tiers = [
        Scale(windows: 30, spaces: 20, displays: 2, agents: 6, widgets: 12, rate: 100),
        Scale(windows: 150, spaces: 60, displays: 4, agents: 24, widgets: 50, rate: 1000),
        Scale(windows: 1000, spaces: 200, displays: 16, agents: 100, widgets: 200, rate: 10000),
    ]
}

@inline(__always) func mix(_ x: UInt64, _ v: UInt64) -> UInt64 {
    (x ^ v) &* 1_099_511_628_211
}

struct Row {
    var generation, space, app, sequence, value: UInt32
}
struct Graph {
    let scale: Scale
    var rows: [Row] = []
    var byID: [UInt32: Int] = [:]
    var processes: [UInt32] = []
    var counts: [UInt32] = []
    var routes: [UInt32] = []
    var displays: [UInt32] = []
    var clients: [UInt32] = []
    var intent: UInt32 = 0
    var revision: UInt32 = 0

    init(_ s: Scale) {
        scale = s
        rows.reserveCapacity(s.windows)
        byID.reserveCapacity(s.windows)
        for i in 0..<(s.windows + 2) / 3 { processes.append(UInt32(i + 900)) }
        for i in 0..<s.displays { displays.append(UInt32(i + 70)) }
        for i in 0..<s.spaces {
            routes.append(UInt32(i % s.displays))
            counts.append(0)
        }
        for i in 0..<s.agents { clients.append(UInt32(i % s.displays)) }
        for i in 0..<s.windows {
            let space = i % s.spaces
            rows.append(
                Row(generation: 1, space: UInt32(space), app: UInt32(i / 3), sequence: 0, value: UInt32(i)))
            counts[space] += 1
            byID[UInt32(i + 100)] = i
        }
    }

    @inline(never) func lookup(_ step: Int) -> UInt64 {
        let id = UInt32((step * 37) % scale.windows + 100)
        guard let i = byID[id] else { return 0 }
        let r = rows[i]
        return UInt64(
            r.value + processes[Int(r.app)] + displays[Int(routes[Int(r.space)])] + counts[Int(r.space)])
    }

    // A late partial observation cannot clear occupancy or override a newer value.
    mutating func reduce(_ step: Int) -> Int {
        let i = (step * 37) % scale.windows
        let seq = UInt32(step + 1)
        let old = rows[i]
        if (step % 11 == 0 ? old.sequence : seq) > old.sequence {
            if step % 7 == 0 {
                let next = (Int(old.space) + 1) % scale.spaces
                counts[Int(old.space)] -= 1
                rows[i].space = UInt32(next)
                counts[next] += 1
            }
            rows[i].sequence = seq
            rows[i].value = seq &* 17
            revision &+= 1
        }
        return i
    }

    mutating func retire(_ step: Int) -> UInt64 {
        let i = (step * 37) % scale.windows
        let id = UInt32(i + 100)
        let old = rows[i]
        precondition(byID.removeValue(forKey: id) == i)
        counts[Int(old.space)] -= 1
        let next = (Int(old.space) + 1) % scale.spaces
        rows[i] = Row(
            generation: old.generation + 1, space: UInt32(next), app: old.app, sequence: 0, value: 0)
        byID[id] = i
        counts[next] += 1
        precondition(rows[byID[id]!].generation != old.generation)
        return UInt64(rows[i].generation) << 32 | UInt64(counts[next])
    }

    mutating func admit(_ step: Int) -> UInt64 {
        let id = UInt32((step * 37) % scale.windows + 100)
        let token = intent
        if step % 5 == 0 { intent &+= 1 }
        guard let i = byID[id], rows[i].generation == 1 else { return 1 }
        if token != intent { return 2 }
        if step % 13 == 0 { return 3 }
        let space = Int(rows[i].space)
        return routes[space] == clients[step % clients.count] ? 4 : 5
    }

    // Project one changed row to permitted clients. The caller owns the destination.
    func publish(_ i: Int, _ out: UnsafeMutableBufferPointer<Change>) -> Int {
        let r = rows[i]
        let d = routes[Int(r.space)]
        var n = 0
        for c in clients.indices where clients[c] == d {
            out[n] = Change(
                id: UInt32(i + 100), generation: r.generation,
                workspace: r.space, value: r.value ^ UInt32(c))
            n += 1
        }
        return n
    }

    // Deliberately expensive comparison with incremental publication.
    @inline(never) func fullProjection() -> UInt64 {
        var h: UInt64 = 0
        for c in clients.indices {
            for r in rows where routes[Int(r.space)] == clients[c] {
                h = mix(h, UInt64(r.value ^ UInt32(c)))
            }
        }
        return h
    }

    @inline(never) func snapshot() -> UInt64 {
        var list: [Change] = []
        list.reserveCapacity(rows.count)
        for (i, r) in rows.enumerated() {
            list.append(
                Change(id: UInt32(i + 100), generation: r.generation, workspace: r.space, value: r.value))
        }
        list.withUnsafeBytes { consume($0.baseAddress, $0.count) }
        return UInt64(list.count) << 32 | UInt64(list.last!.value)
    }

    // Publishes an immutable view then mutates with a reader still attached.
    @inline(never) mutating func retained(_ step: Int) -> UInt64 {
        let old = rows
        let i = reduce(step)
        old.withUnsafeBytes { consume($0.baseAddress, $0.count) }
        return UInt64(old[i].value) << 32 | UInt64(rows[i].value)
    }

    func invariant() -> UInt64 {
        var observed = Array(repeating: UInt32(0), count: counts.count)
        var h: UInt64 = 0
        for (i, r) in rows.enumerated() {
            precondition(byID[UInt32(i + 100)] == i)
            observed[Int(r.space)] += 1
            for v in [r.generation, r.space, r.app, r.sequence, r.value] { h = mix(h, UInt64(v)) }
        }
        precondition(observed == counts)
        return mix(h, UInt64(revision))
    }
}
