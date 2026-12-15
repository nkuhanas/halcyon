import AeroSpaceReader
import DesktopCore
import Foundation
import LocalSystem
import Observer

private struct Platform: PlatformEvidence {
    var main = true
    var missing = false
    func panels() throws -> [PanelSample] {
        [PanelSample(42, builtIn: true, main: main, x: 0, y: 0, width: 1600, height: 900)]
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
    let body = names.map { "\($0)\t42\t\($0 == "9")\t\($0 == "9")\n" }.joined()
    func sample(
        _ data: String, counts: String? = " 9 9 11 \n", focus: String = "9", age: Tick = 0,
        missing: Bool = false
    ) throws -> Observation {
        var r = Observation(failure: .unavailable)
        r.version = .value("fixture", at: 1)
        r.displays = .value(try Platform().panels(), at: 1)
        let c = counts.map { Publication.File(Data($0.utf8), age: age) }
        let note = Publication(Publication.File(Data(data.utf8), age: age), counts: c)
        try reader.reconcile(
            note, focus: FocusHint(focus, alias: 56, received: 1), at: 1,
            platform: Platform(missing: missing), into: &r)
        return r
    }
    try rejected("duplicate slot") { _ = try sample(body + body) }
    try rejected("truncation") { _ = try sample(String(body.dropLast())) }
    try rejected("bad flag") { _ = try sample(body + "new\t42\tfalse\tbad\n") }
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
    let root = base.appendingPathComponent("sketchybar-workspaces-\(getuid())")
    let snapshot = root.appendingPathComponent("snapshot.tsv")
    let counts = root.appendingPathComponent("occupied.txt")
    let fm = FileManager.default
    try fm.createDirectory(
        at: base, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: base) }
    let fd = open(base.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    guard fd >= 0 else { throw Failure.mismatch("fixture directory") }
    defer { close(fd) }
    try rejected("missing directory") { _ = try Publication.read(beneath: fd) }
    try fm.createDirectory(
        at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    try rejected("missing placement") { _ = try Publication.read(beneath: fd) }
    try Data("123\n".utf8).write(to: snapshot)
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: snapshot.path)
    let value = try Publication.read(beneath: fd)
    try check(value.occupancy == nil && value.placements.data.count == 4, "independent publications")
    try fm.createSymbolicLink(at: counts, withDestinationURL: snapshot)
    let noCounts = try Publication.read(beneath: fd)
    try check(noCounts.occupancy == nil, "symlink summary")
    try fm.removeItem(at: counts)
    try fm.linkItem(at: snapshot, to: counts)
    try rejected("hardlink placement") { _ = try Publication.read(beneath: fd) }
    try fm.removeItem(at: counts)
    try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: snapshot.path)
    try rejected("public placement") { _ = try Publication.read(beneath: fd) }
    try fm.removeItem(at: snapshot)
    guard mkfifo(snapshot.path, 0o600) == 0 else { throw Failure.mismatch("pipe fixture") }
    try rejected("blocking file") { _ = try Publication.read(beneath: fd) }
    try fm.removeItem(at: snapshot)
    try fm.createSymbolicLink(at: snapshot, withDestinationURL: counts)
    try rejected("link placement") { _ = try Publication.read(beneath: fd) }
}
