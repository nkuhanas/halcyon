import Foundation

struct Engine {
    var g: Graph
    var t: Tree

    init(_ s: Scale, _ deep: Bool) {
        g = Graph(s)
        t = Tree(s.windows, deep)
    }

    @inline(never) mutating func apply(_ action: Int, _ step: Int, _ out: UnsafeMutableBufferPointer<Change>)
        -> (UInt64, Int)
    {
        switch action {
        case 0: return (Graph(g.scale).lookup(step), 0)
        case 1: return (g.lookup(step), 0)
        case 2:
            let i = g.reduce(step)
            return (UInt64(g.rows[i].value), 0)
        case 3: return (g.retire(step), 0)
        case 4: return (g.snapshot(), 0)
        case 5: return (g.retained(step), 0)
        case 6:
            let i = g.reduce(step)
            return (UInt64(i), g.publish(i, out))
        case 7:
            _ = g.reduce(step)
            return (g.fullProjection(), 0)
        case 8: return (g.admit(step), 0)
        case 9: return (Tree(t.n, false).nodes[t.n - 1].f.token, 0)
        case 10: return (t.focus(step), 0)
        case 11: return (t.resolve(step), 0)
        case 12, 13: return (t.move(step), 0)
        case 14: return (t.solo(step), 0)
        case 15:
            let i = g.reduce(step)
            let admission = g.admit(step)
            // A background layout plan is independent of granting foreground input.
            let h = mix(t.move(step), admission)
            return (h, g.publish(i, out))
        case 16: return (UInt64(step), 0)
        case 17:
            // Return the complete set of frames to the shell, encoded in four 32-bit lanes.
            let h = t.resolve(step)
            for i in 0..<t.n {
                let f = t.nodes[i].f
                out[i] = Change(
                    id: UInt32(f.x), generation: UInt32(f.y), workspace: UInt32(f.w), value: UInt32(f.h))
            }
            return (h, t.n)
        default: fatalError("unknown workload")
        }
    }
}

func fold(_ initial: UInt64, _ out: UnsafeMutableBufferPointer<Change>, _ count: Int) -> UInt64 {
    var h = initial
    for i in 0..<count {
        let x = out[i]
        h = mix(
            mix(h, UInt64(x.id) << 32 | UInt64(x.generation)),
            UInt64(x.workspace) << 32 | UInt64(x.value))
    }
    return h
}

#if !PIPELINE
    @main struct Study {
        static func main() {
            let tier = Int(CommandLine.arguments[1])!
            let s = Scale.tiers[tier]
            precondition(MemoryLayout<Change>.stride == 16 && MemoryLayout<Result>.stride == 16)
            var changes = Array(repeating: Change(), count: max(s.agents, s.windows))
            #if BRIDGE
                let mode = CommandLine.arguments[2]
                let actions = mode == "hybrid" ? [15] : [15, 16, 17]
            #else
                let actions = Array(0..<18)
            #endif
            for id in actions {
                let config = plan(Int32(id), Int32(tier))
                #if !BRIDGE
                    var engine = Engine(s, id == 13)
                #else
                    var graph = mode == "hybrid" ? Graph(s) : nil
                #endif
                #if BRIDGE
                    guard let external = lab_v1_create(Int32(tier), mode == "hybrid" ? 2 : 0) else {
                        fatalError()
                    }
                    defer { lab_v1_destroy(external) }
                    let invalid = lab_v1_step(external, 17, 0, nil, 0)
                    precondition(invalid.written == UInt64.max)
                #endif
                changes.withUnsafeMutableBufferPointer { out in
                    var h: UInt64 = 0
                    let batch = Int(config.batch)
                    let warm = Int(config.warm)
                    let rounds = Int(config.rounds)
                    for round in 0..<(warm + rounds) {
                        if round == warm { bench_plan(Int32(id), Int32(tier)) }
                        let start = now_ns()
                        for j in 0..<batch {
                            let step = round * batch + j
                            let value: (UInt64, Int)
                            #if BRIDGE
                                if mode == "hybrid" {
                                    let i = graph!.reduce(step)
                                    let admission = graph!.admit(step)
                                    let r = lab_v1_step(
                                        external, 12, UInt32(step), out.baseAddress, out.count)
                                    precondition(r.written == 0)
                                    value = (mix(r.digest, admission), graph!.publish(i, out))
                                } else if id == 16 {
                                    value = (lab_v1_identity(UInt64(step)), 0)
                                } else {
                                    let r = lab_v1_step(
                                        external, UInt32(id), UInt32(step), out.baseAddress, out.count)
                                    precondition(r.written <= out.count)
                                    value = (r.digest, Int(r.written))
                                }
                            #else
                                value = engine.apply(id, step, out)
                            #endif
                            h = mix(h, fold(value.0, out, value.1))
                        }
                        if round >= warm { bench_sample(now_ns() - start) }
                    }
                    bench_end(h, UInt64(rounds * batch), 0, 0, 0)
                }
                #if !BRIDGE
                    print(
                        "{\"check\":\(id),\"graph\":\"\(engine.g.invariant())\",\"tree\":\"\(engine.t.invariant())\"}"
                    )
                #endif
            }
        }
    }
#endif
