import Foundation

struct Report: Encodable {
    var splits: [Golden] = []
    var canonical: [String] = []
    var trace: [String] = []
}

@main enum Check {
    static func main() {
        do {
            let arguments = CommandLine.arguments
            guard (2...4).contains(arguments.count),
                let seed = UInt64(arguments.count > 2 ? arguments[2] : "0")
            else { throw Failure("usage: halcyon-plan-fixtures DIRECTORY [SEED [--json|--trace|--soak]]") }
            let root = URL(fileURLWithPath: arguments[1], isDirectory: true)
            func read<T: Decodable>(_ name: String) throws -> T {
                try JSONDecoder().decode(T.self, from: Data(contentsOf: root.appendingPathComponent(name)))
            }
            let fixture: SplitFixtures = try read("p0.json")
            let storage = Storage(seed: seed)
            var report = Report()
            func check(_ name: String, _ test: () throws -> Void) throws {
                do { try test() } catch { throw Failure("\(name) · \(error)") }
            }
            try check("P0") { try fixture.check(read("expected.json"), storage: storage, report: &report) }
            try check("insertion", checkInsertion)
            try check("moves", checkMoves)
            try check("topology") { try checkTopology(storage: storage, report: &report) }
            try check("three banks", checkThreeBanks)
            try check("evidence", checkRejections)
            try check("adversarial", checkAdversarial)
            try check("edits", checkLocalEdits)
            try check("minima", checkMinima)
            try check("overlays") { try checkOverlays(storage: storage, report: &report) }
            let mode = arguments.count < 4 ? "" : arguments[3]
            let seeds: [UInt64] = mode == "--soak" ? Array(1...256) : [7, 89, 4097, 9953]
            try check("properties") { try propertyChecks(storage: storage, seeds: seeds, report: &report) }
            switch mode {
            case "--json":
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                print(String(decoding: try encoder.encode(report), as: UTF8.self))
            case "--trace": print(report.trace.joined(separator: "\n\n"))
            case "--soak": print("PASS · 256 generator seeds, 65,536 transitions and depth 1,000")
            case "": print("PASS · 12 splits, topology, fences, edits, overlays, 1,024 transitions and depth 1,000")
            default: throw Failure("unsupported output")
            }
        } catch {
            FileHandle.standardError.write(Data("FAIL · \(error)\n".utf8))
            exit(1)
        }
    }
}
