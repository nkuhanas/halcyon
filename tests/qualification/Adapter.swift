import AeroSpaceReader
import DesktopCore
import Foundation
import LocalSystem
import Observer

private struct Platform: PlatformEvidence {
    var main = true
    var missing = false
    var second = false
    func screenOrder() throws -> [UInt32] { second ? [1, 2] : [1] }
    func panels() throws -> [PanelSample] {
        let panel = PanelSample(1, builtIn: true, main: main, x: 0, y: 0, width: 1600, height: 900)
        if !second { return [panel] }
        return [panel, PanelSample(2, builtIn: false, main: false, x: -800, y: 0, width: 800, height: 900)]
    }
    func windows() throws -> [UInt32: Int32] { missing ? [:] : [56: 7] }
    func incarnation(_ pid: Int32) throws -> UInt64 { 9 }
}
func rejected(_ label: String, _ op: () throws -> Void) throws {
    do { try op() } catch { return }
    throw Failure.mismatch("unexpectedly accepted \(label)")
}
func adapterCases() throws {
    let profile = try JSONDecoder().decode(
        [String: [String]].self, from: fixture("tests/fixtures/aerospace-read-profile.json"))
    try check(
        profile == Dictionary(uniqueKeysWithValues: Query.allCases.map { ($0.rawValue, $0.arguments) }),
        "command vectors changed")
    try check(
        Set(Action.allCases.map(\.rawValue)) == [
            "status", "snapshot", "watch", "explain", "health", "capabilities",
        ],
        "registry contains unexpected capabilities")
    let unavailableDesk = fresh(try Profile.load())
    let empty = Registry.answer(
        Request(.snapshot), desktop: unavailableDesk, health: Health(), origin: .finite, at: 0)
    try check(
        empty.windows == nil && empty.workspaces == nil && empty.displays == nil
            && empty.text.contains("unknown"),
        "absent observation presented as empty")
    let p = try Profile.load()
    let tool = "0.22.1-Beta 381b3e2b6436024636138a3df11d2922860b1830"
    let text = "aerospace CLI client version: \(tool)\nAeroSpace.app server version: \(tool)\n"
    _ = try Normalizer.verifyVersion(Data(text.utf8))
    try rejected("version drift") { _ = try Normalizer.verifyVersion(Data(text.dropLast(4).utf8)) }
    try check(Query.allCases == [.version, .hints], "unexpected provider command")
    let reader = Normalizer(policy: p, salt: "test")
    let names = (1...20).map(String.init) + ["0", "solo3", "test-secret"]
    let body = names.map { "\($0)\t1\t\($0 == "9")\t\($0 == "9")\n" }.joined()
    func sample(
        _ data: String, counts: String? = " 9 9 11 \n", focus: String = "9", age: Tick = 0,
        missing: Bool = false, at t: Tick = 1
    ) throws -> Observation {
        var r = Observation(failure: .unavailable)
        r.version = .value("fixture", at: t)
        r.displays = .value(try Platform().panels(), at: t)
        let c = counts.map { Publication.File(Data($0.utf8), age: age) }
        let note = Publication(Publication.File(Data(data.utf8), age: age), counts: c)
        try reader.reconcile(
            note, focus: FocusHint(focus, alias: 56, received: t), at: t,
            platform: Platform(missing: missing), into: &r)
        return r
    }
    try rejected("duplicate slot") { _ = try sample(body + body) }
    try rejected("truncation") { _ = try sample(String(body.dropLast())) }
    try rejected("bad flag") { _ = try sample(body + "new\t1\tfalse\tbad\n") }
    let hidden = try sample(body, counts: nil, missing: true)
    try check(hidden.windows.value == nil && hidden.publishedCounts == nil, "invented empty evidence")
    let conflict = try sample(body, focus: "2")
    try check(conflict.focus.value == nil, "mixed focus channels")
    let skew = try sample(body, counts: " 11 \n")
    try check(skew.windows.value == nil && skew.publishedCounts == nil, "hidden occupancy contradiction")
    let malformed = try sample(body, counts: " 1 21 \n")
    try check(malformed.windows.value == nil, "foreign counts")
    var old = fresh(p)
    try apply(try sample(body, age: 5 * sec), 1, &old)
    try check(
        old.state(.membership, at: 2).quality == .stale
            && old.state(.placement, at: 2).ageNs == 5 * sec + 1, "publication age reset")
    var desktop = fresh(p)
    try apply(try sample(body), 1, &desktop)
    let request = Request(.snapshot)
    let view = Registry.answer(request, desktop: desktop, health: Health(), origin: .finite, at: 2)
    try check(
        view.focus == slot(9) && view.quality == .partial && view.windows == nil
            && view.reportedWindows?.count == 1
            && view.coverage?.completeMembership == false
            && view.workspaces?[8].occupied == nil && view.workspaces?[8].reportedOccupied == 2
            && view.workspaces?.count == 23, "adapter parity")
    try check(view.banks?.map(\.state) == ["reported-matched", "reported-fallback"], "fallback")
    try check(view.workspaces?.filter { $0.kind == .internalCandidate }.count == 2, "stash classification")
    let data = try Wire.encode(view)
    try check(!String(decoding: data, as: UTF8.self).contains("test-secret"), "private name disclosure")
    let decoded = try JSONDecoder().decode(Reply.self, from: data)
    try check(view.text == decoded.text, "text JSON parity")
    // A leaf-only report has no record for an empty visible space.
    // Don't drop the other bank or report every slot hidden.
    do {
        let two = Platform(second: true)
        let projected = (1...20).map { "\($0)\t\($0 <= 10 ? 1 : 2)\t\($0 == 9)\t\($0 == 9)\n" }.joined()
        let note = Publication(.init(Data(projected.utf8), age: 0),
                               counts: .init(Data(" 9 9 11 \n".utf8), age: 0), configured: true)
        var observation = Observation(failure: .unavailable)
        observation.displays = .value(try two.panels(), at: 1)
        observation.version = .value("test", at: 1)
        try reader.reconcile(note, focus: nil, at: 1, platform: two, into: &observation)
        var target = fresh(p)
        try apply(observation, 1, &target)
        let result = Registry.answer(request, desktop: target, health: Health(), origin: .finite, at: 2)
        let roundTrip = try JSONDecoder().decode(Reply.self, from: Wire.encode(result))
        try check(roundTrip.quality == .partial && roundTrip.workspaces?.count == 20 &&
                  roundTrip.workspaces?[8].visible == true && roundTrip.workspaces?[7].visible == false &&
                  roundTrip.workspaces?.suffix(10).allSatisfy { $0.visible == nil } == true &&
                  roundTrip.workspaces?[10].reportedOccupied == 1 && roundTrip.text.contains("Visibility unknown") &&
                  roundTrip.coverage?.completeMembership == false, "an empty display lost both banks")
        let rows = observation.placement.value!
        for placement in [Reading<[PlacementSample]>.value(rows, at: 1),
                          .reported(rows, at: 1, priorAge: 0, reason: .indirectPublication),
                          .reported(rows.map { PlacementSample($0.space, display: $0.display,
                              visible: $0.visible || $0.space.id == slot(1)) }, at: 1,
                                    priorAge: 0, reason: .configuredAssignment)] {
            var refusal = fresh(p)
            observation.placement = placement
            try apply(observation, 1, &refusal)
            try check(refusal.state(.placement, at: 2).quality == .conflicting, "contradictory visibility accepted")
        }
        let empty = projected.replacingOccurrences(of: "true", with: "false")
        let quiet = Publication(.init(Data(empty.utf8), age: 0), counts: nil, configured: true)
        var missing = Observation(failure: .unavailable)
        missing.displays = observation.displays
        missing.version = observation.version
        try reader.reconcile(quiet, focus: FocusHint("8", alias: nil, received: 1),
                             at: 1, platform: two, into: &missing)
        var blank = fresh(p)
        try apply(missing, 1, &blank)
        let unobserved = Registry.answer(request, desktop: blank, health: Health(), origin: .finite, at: 2)
        try check(unobserved.workspaces?.allSatisfy { $0.visible == nil } == true &&
                  unobserved.workspaces?.count == 20 && unobserved.focus == nil &&
                  unobserved.quality == .partial, "fabricated focus or visibility")
    }
    let filtered = try Request.parse(["snapshot", "--bank", "2"])
    let scoped = Registry.answer(filtered, desktop: desktop, health: Health(), origin: .finite, at: 2)
    try check(
        scoped.windows == nil && scoped.reportedWindows == nil && scoped.focus == nil
            && scoped.workspaces?.count == 10, "bank scope"
    )
    try check(
        desktop.expire(at: 2 * sec + 1) && desktop.state(.focus, at: 2 * sec + 1).quality == .stale,
        "partial evidence did not expire")
    var reports = fresh(p)
    try apply(try sample(body), 1, &reports)
    var changed = try sample(body, counts: " 9 11 \n")
    changed.publishedCounts = [slot(9): 1]
    guard let pending = reports.begin(at: 1) else { throw Failure.mismatch("second report") }
    try check(
        reports.finish(pending, with: changed, at: 2) == nil
            && reports.journal.last?.change == .reportsChanged,
        "reported count mistaken for a membership event")
    try missingReportCases(p) { counts, missing, t in
        try sample(body, counts: counts, missing: missing, at: t)
    }
    try publicationCases()
    try rejected("unsupported policy") { _ = try Profile.parse(Data(#"{"version":2}"#.utf8)) }
    for invalid in [
        ["quit"], ["observe", "--exec"], ["watch", "--fresh"], ["snapshot", "--bank", "3"],
        ["status", "--json", "--json"], ["watch", "--limit", "1001"], ["health", "--after", "0"],
        ["status", "--provider", "/tmp/tool"],
    ] {
        try rejected("unknown command") { _ = try Request.parse(invalid) }
    }
    let a = try Wire.encode(request)
    let b = try Wire.request(a)
    try check(b == request, "wire roundtrip")
    for prefix in [#"{"action":"snapshot","#, #"{"effect":"write","#, #"{"action":"quit","#] {
        try rejected("unknown field") { _ = try Wire.request(Data(prefix.utf8) + a.dropFirst()) }
    }
    var frames = Frames(limit: 768)
    let bytes = Frames.encode(a)
    for byte in bytes.dropLast() {
        try frames.append(Data([byte]))
        let partial = try frames.pop()
        try check(partial == nil, "short frame")
    }
    try frames.append(Data(bytes.suffix(1)))
    let full = try frames.pop()
    try check(full == a && frames.held == 0, "split input")
    try rejected("oversized") {
        try frames.append(Data(repeating: 255, count: 4))
        _ = try frames.pop()
    }
    let unavailable = try OneShot.run(Request(.health), policy: p, makePort: { throw Reason.absent })
    try check(
        unavailable.quality == .unavailable && unavailable.health?.lastFailure == .absent,
        "unavailable provider")
    print(
        "PASS · adapter transcripts, conflict refusal, hidden names, bank scope, strict frames and CLI parity"
    )
}
private func publicationCases() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let root = base.appendingPathComponent(Publication.directory)
    let snapshot = root.appendingPathComponent("windows.tsv")
    let counts = root.appendingPathComponent("focus.tsv")
    let fm = FileManager.default
    try fm.createDirectory(
        at: base, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: base) }
    let fd = open(base.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    guard fd >= 0 else { throw Failure.mismatch("fixture directory") }
    defer { close(fd) }
    try rejected("missing directory") { _ = try Publication.inputs(beneath: fd) }
    try fm.createDirectory(
        at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    try rejected("missing placement") { _ = try Publication.inputs(beneath: fd) }
    try Data("123\n".utf8).write(to: snapshot)
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: snapshot.path)
    let value = try Publication.inputs(beneath: fd)
    try check(value.focus == nil && value.table.data.count == 4, "independent publications")
    try fm.createSymbolicLink(at: counts, withDestinationURL: snapshot)
    try rejected("symlink focus") { _ = try Publication.inputs(beneath: fd) }
    try fm.removeItem(at: counts)
    try fm.linkItem(at: snapshot, to: counts)
    try rejected("hardlink placement") { _ = try Publication.inputs(beneath: fd) }
    try fm.removeItem(at: counts)
    try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: snapshot.path)
    try rejected("public placement") { _ = try Publication.inputs(beneath: fd) }
    try fm.removeItem(at: snapshot)
    guard mkfifo(snapshot.path, 0o600) == 0 else { throw Failure.mismatch("pipe fixture") }
    try rejected("blocking file") { _ = try Publication.inputs(beneath: fd) }
    try fm.removeItem(at: snapshot)
    try fm.createSymbolicLink(at: snapshot, withDestinationURL: counts)
    try rejected("link placement") { _ = try Publication.inputs(beneath: fd) }
}

// All missing publications arrive before the original 5 s TTL. A missing read cannot
// refresh a report even when the two readings happen to share the same reason.
private func missingReportCases(
    _ policy: DesktopPolicy, sample: (String?, Bool, Tick) throws -> Observation
) throws {
    var d = fresh(policy)
    func reply(_ action: Action, _ t: Tick, bank: Int? = nil) throws -> Reply {
        var request = Request(action)
        request.bank = bank
        let value = Registry.answer(request, desktop: d, health: Health(), origin: .cached, at: t)
        let decoded = try JSONDecoder().decode(Reply.self, from: Wire.encode(value))
        try check(decoded.coverage?.completeMembership == false, "complete membership claimed")
        try check(decoded.text == value.text, "text/JSON divergence")
        return decoded
    }
    try apply(sample(" 9 9 \n", false, ms), ms, &d)
    let seed = try reply(.snapshot, ms)
    try check(
        seed.workspaces?[8].reportedOccupied == 2 && seed.reportedWindows?.count == 1
            && seed.text.contains("~2"), "missing seed")
    d.invalidate(at: 2 * ms)
    try check(d.state(.membership, at: 2 * ms).quality == .stale, "hint ignored")

    for t in [3 * ms, 100 * ms, 4 * sec] {
        try apply(sample(nil, true, t), t, &d)
        let snapshot = try reply(.snapshot, t)
        let status = try reply(.status, t, bank: 1)
        let explanation = try reply(.explain, t)
        let state = d.state(.membership, at: t)
        let row = snapshot.text.split(separator: "\n").first { $0.hasPrefix("owner.9 ") } ?? ""
        let transition = explanation.journal?.last
        try check(
            state.quality == .partial && state.reason == .incompleteInventory
                && state.attemptedSequence == d.sequence && !state.hasEvidence
                && state.reportSource == nil && state.ageNs == nil
                && snapshot.coverage?.windowUniverse == "unavailable"
                && snapshot.reportedWindows == nil && snapshot.windows == nil
                && snapshot.workspaces?.count == 23 && status.workspaces?.count == 10
                && [snapshot, status].allSatisfy {
                    $0.workspaces?.allSatisfy { $0.occupied == nil && $0.reportedOccupied == nil } == true
                        && $0.text.contains("occupancy unknown")
                }
                && row.contains("?") && !row.contains("~")
                && transition?.change == .degraded && transition?.reason == .incompleteInventory
                && transition?.source.sequence == d.sequence && d.latestFailure == .incompleteInventory
                && explanation.text.contains("degraded · incompleteInventory"),
            "missing report \(t): \(row) age=\(String(describing: state.ageNs)) journal=\(transition?.change.rawValue ?? "?")"
        )
    }
    try apply(sample(nil, false, 4 * sec + ms), 4 * sec + ms, &d)
    let candidate = try reply(.snapshot, 4 * sec + ms)
    try check(
        candidate.reportedWindows?.count == 1
            && candidate.reportedWindows?.first?.generation != seed.reportedWindows?.first?.generation
            && candidate.workspaces?[8].reportedOccupied == nil, "candidate revived an old count or alias")
    try apply(sample(" 9 \n", true, 4 * sec + 2 * ms), 4 * sec + 2 * ms, &d)
    let replacement = try reply(.snapshot, 4 * sec + 2 * ms)
    try check(
        replacement.workspaces?[8].reportedOccupied == 1 && replacement.text.contains("~1")
            && d.latestFailure == nil
            && d.state(.membership, at: 4 * sec + 2 * ms).reportRevision == d.revision,
        "replacement report not recognized")
    print("PASS · owner.9 ~2 → hint → three missing publications → candidate only → ~1, JSON/text/journal")
}

func ordinalCases() throws {
    struct Screens: PlatformEvidence {
        let order: [UInt32]
        let tokens: [UInt32]
        func screenOrder() throws -> [UInt32] { order }
        func panels() throws -> [PanelSample] {
            // Even two valid tokens in the opposite order must not silently swap banks.
            [
                PanelSample(tokens[0], builtIn: true, main: false, x: 100, y: 0, width: 100, height: 80),
                PanelSample(tokens[1], builtIn: false, main: true, x: 0, y: 0, width: 100, height: 80),
            ]
        }
        func windows() throws -> [UInt32: Int32] { [:] }
        func incarnation(_ pid: Int32) throws -> UInt64 { throw Reason.unavailable }
    }
    let policy = try Profile.load()
    let reader = Normalizer(policy: policy, salt: "test")
    func sample(order: [UInt32], secondary: Int = 2, tokens: [UInt32] = [1, 2]) throws -> Observation {
        let host = Screens(order: order, tokens: tokens)
        var r = Observation(failure: .unavailable)
        r.version = .value("fixture", at: 1)
        r.displays = .value(try host.panels(), at: 1)
        let lines = (1...20).map {
            "\($0)\t\($0 <= 10 ? secondary : 1)\t\($0 == 1 || $0 == 11)\t\($0 == 1)\n"
        }.joined()
        let note = Publication(Publication.File(Data(lines.utf8), age: 0), counts: nil)
        try reader.reconcile(note, focus: nil, at: 1, platform: host, into: &r)
        return r
    }
    var d = fresh(policy)
    try apply(sample(order: [2, 1]), 1, &d)
    let view = Registry.answer(Request(.snapshot), desktop: d, health: Health(), origin: .finite, at: 2)
    try check(
        view.banks?.map(\.state) == ["reported-matched", "reported-matched"]
            && view.workspaces?.first?.display == view.displays?.first(where: \.builtIn)?.id
            && view.coverage?.completeMembership == false,
        "rail ordinals mistaken for display IDs \(view.banks?.map(\.state) ?? [])")
    let arbitrary = try sample(order: [755, 42], tokens: [42, 755])
    try check(
        arbitrary.placement.value?.map(\.display) == Array(repeating: 42, count: 10)
            + Array(repeating: 755, count: 10), "nonordinal display IDs")
    for order: [UInt32] in [[], [2], [1, 2], [2, 2], [2, 77], [2, 1, 77]] {
        try rejected("incoherent display samples") { _ = try sample(order: order) }
    }
    try rejected("ordinal outside current screen list") { _ = try sample(order: [2, 1], secondary: 3) }
    print("PASS · one-based rail ordinals resolve to checked display tokens or fail closed")
}
