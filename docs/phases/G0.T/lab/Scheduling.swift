import Foundation

private actor Owner {
    var store: Graph
    init(_ scale: Scale) { store = Graph(scale) }
    func submit(_ step: Int, _ count: Int) -> UInt64 {
        var result: UInt64 = 0
        for i in step..<(step + count) {
            let j = store.reduce(i)
            result = mix(result, UInt64(store.rows[j].value))
        }
        return result
    }
}

// Isolate update + retention from app framework costs.
private final class Item {
    let value: UInt64
    init(_ i: Int) { value = UInt64(i) }
}
private struct DTO: Codable, Equatable {
    let id, generation, workspace, owner, value: UInt32
}
private func regular(_ name: String, _ count: Int, batch: Int = 1, work: (Int) -> UInt64) {
    var h: UInt64 = 0
    for i in 0..<(count + 32) {
        if i == 32 { bench_begin(name, count) }
        let start = now_ns()
        h = mix(h, work(i))
        if i >= 32 { bench_sample(now_ns() - start) }
    }
    bench_end(h, UInt64(count * batch), 0, 0, 0)
}

@main struct Scheduling {
    static func main() async throws {
        let s = Scale.tiers[Int(CommandLine.arguments[1])!]
        for mode in ["actorHop", "detached", "actor32"] {
            let owner = Owner(s)
            let batch = mode == "actor32" ? 32 : 1
            var h: UInt64 = 0
            let count = 2400
            for i in 0..<(count + 64) {
                if i == 64 { bench_begin(mode, count) }
                let start = now_ns()
                let v: UInt64
                if mode == "detached" {
                    v = await Task.detached { await owner.submit(i, 1) }.value
                } else {
                    v = await owner.submit(i * batch, batch)
                }
                h = mix(h, v)
                if i >= 64 { bench_sample(now_ns() - start) }
            }
            bench_end(h, UInt64(count * batch), 1, 0, 0)
        }
        var refs = [Item]()
        var values = [UInt64]()
        refs.reserveCapacity(64)
        values.reserveCapacity(64)
        regular("references", 2000, batch: 64) { i in
            refs.removeAll(keepingCapacity: true)
            for k in i..<(i + 64) { refs.append(Item(k)) }
            refs.withUnsafeBytes { consume($0.baseAddress, $0.count) }
            return refs[i % 64].value
        }
        regular("values", 2000, batch: 64) { i in
            values.removeAll(keepingCapacity: true)
            for k in i..<(i + 64) { values.append(UInt64(k)) }
            values.withUnsafeBytes { consume($0.baseAddress, $0.count) }
            return values[i % 64]
        }

        let image = (0..<s.windows).map { i in
            DTO(
                id: UInt32(100 + i), generation: 1, workspace: UInt32(i % s.spaces), owner: UInt32(i / 3),
                value: UInt32(i * 17))
        }
        let json = JSONEncoder()
        let parser = JSONDecoder()
        let plist = PropertyListEncoder()
        let decoder = PropertyListDecoder()
        plist.outputFormat = .binary
        let document = try json.encode(image)
        let binary = try plist.encode(image)
        let roundtrip1 = try parser.decode([DTO].self, from: document)
        let roundtrip2 = try decoder.decode([DTO].self, from: binary)
        precondition(roundtrip1 == image && roundtrip2 == image)
        let count = s.windows > 500 ? 110 : 360
        regular("jsonEncode", count) { _ in
            let data = try! json.encode(image)
            data.withUnsafeBytes { consume($0.baseAddress, $0.count) }
            return UInt64(data.count)
        }
        regular("jsonDecode", count) { i in
            let decoded = try! parser.decode([DTO].self, from: document)
            return UInt64(decoded[i % s.windows].value)
        }
        regular("plistEncode", count) { _ in
            let data = try! plist.encode(image)
            data.withUnsafeBytes { consume($0.baseAddress, $0.count) }
            return UInt64(data.count)
        }
        regular("plistDecode", count) { i in
            let decoded = try! decoder.decode([DTO].self, from: binary)
            return UInt64(decoded[i % s.windows].value)
        }
        print(
            "{\"case\":\"wire\",\"json\":\(document.count),\"plist\":\(binary.count),\"flat\":\(s.windows*MemoryLayout<DTO>.stride)}"
        )
    }
}
