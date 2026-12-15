// Closed synthetic case. The child has no desktop adapters, listeners or file-backed state.
import Foundation

enum Action: String, Codable { case get = "fixture.read", set = "fixture.pin.set" }
struct Request: Codable, Equatable {
    let action: Action
    let resource: String
    let key: String
    let revision: Int
    let pinned: Bool?
}
struct Reply: Codable {
    let status: String
    let revision: Int
    let pinned: Bool
}
struct Trial {
    var revision = 0
    var pinned = false
    var prior = [String: (Request, Reply)]()

    func reply(_ status: String) -> Reply {
        Reply(status: status, revision: revision, pinned: pinned)
    }

    mutating func handle(_ data: Data) -> Reply {
        guard data.count < 1024,
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(raw.keys).isSubset(of: ["action", "resource", "key", "revision", "pinned"]),
              let r = try? JSONDecoder().decode(Request.self, from: data),
              !r.key.isEmpty else { return reply("invalid") }
        guard r.resource == "fixture:epoch1:rail" else { return reply("staleTarget") }
        if r.action == .get { return reply("observed") }
        guard let wanted = r.pinned else { return reply("invalid") }
        if let (old, receipt) = prior[r.key] {
            return old == r ? receipt : reply("conflict")
        }
        guard r.revision == revision else { return reply("staleRevision") }
        if pinned != wanted {
            pinned = wanted
            revision += 1
        }
        let receipt = reply("verified")
        prior[r.key] = (r, receipt)
        return receipt
    }
}

if CommandLine.arguments.dropFirst() == ["--fixture"] {
    var trial = Trial()
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    for _ in 0..<16 {
        guard let line = readLine() else { break }
        let reply = trial.handle(Data(line.utf8))
        try FileHandle.standardOutput.write(contentsOf: encoder.encode(reply) + Data([10]))
    }
} else {
    let process = Process()
    let input = Pipe()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    process.arguments = ["--fixture"]
    process.standardInput = input
    process.standardOutput = output
    try process.run()
    let samples = [
        ("fixture.read", "epoch1", "a", 0, nil, "observed"),
        ("fixture.pin.set", "epoch1", "b", 0, true, "verified"),
        ("fixture.pin.set", "epoch1", "b", 0, true, "verified"),
        ("fixture.pin.set", "epoch1", "b", 0, false, "conflict"),
        ("fixture.pin.set", "epoch1", "c", 0, false, "staleRevision"),
        ("fixture.pin.set", "epoch2", "d", 1, false, "staleTarget"),
        ("fixture.pin.set", "epoch1", "e", 1, nil, "invalid"),
        ("fixture.read", "epoch1", "f", 1, nil, "observed"),
    ]
    for (action, epoch, key, rev, value, _) in samples {
        let request = Request(action: Action(rawValue: action)!, resource: "fixture:\(epoch):rail",
                              key: key, revision: rev, pinned: value)
        try input.fileHandleForWriting.write(contentsOf: JSONEncoder().encode(request) + Data([10]))
    }
    try input.fileHandleForWriting.close()
    let lines = output.fileHandleForReading.readDataToEndOfFile().split(separator: 10)
    process.waitUntilExit()
    precondition(process.terminationStatus == 0 && lines.count == samples.count)
    for (i, line) in lines.enumerated() {
        let reply = try JSONDecoder().decode(Reply.self, from: line)
        precondition(reply.status == samples[i].5 && reply.pinned == (i != 0))
        precondition(reply.revision == (i == 0 ? 0 : 1))
        print(reply.status, reply.revision, reply.pinned)
    }
}
