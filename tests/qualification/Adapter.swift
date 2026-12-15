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
    let m = Data(#"[{"monitor-id":1,"monitor-appkit-nsscreen-screens-id":42,"monitor-is-main":true}]"#.utf8)
    var normalizer = Normalizer(policy: p, salt: "test")
    try rejected("mismatched display") { _ = try normalizer.monitors(m, platform: Platform(main: false)) }
    let ds = try normalizer.monitors(m, platform: Platform())
    let names = (1...20).map(String.init) + ["0", "solo3", "test-secret"]
    let objects: [[String: Any]] = names.map {
        [
            "monitor-id": 1, "monitor-appkit-nsscreen-screens-id": 42, "workspace": $0,
            "workspace-is-visible": $0 == "9", "workspace-is-focused": $0 == "9",
        ]
    }
    try rejected("duplicate slot") {
        _ = try normalizer.workspaces(JSONSerialization.data(withJSONObject: objects + objects))
    }
    try rejected("truncated transcript") { _ = try normalizer.workspaces(Data("[{".utf8)) }
    let (spaces, f) = try normalizer.workspaces(JSONSerialization.data(withJSONObject: objects))
    let row = Data(
        #"[{"window-id":56,"window-id-native":56,"app-pid":7,"workspace":"9","monitor-id":1}]"#.utf8)
    try rejected("missing native owner") {
        _ = try normalizer.membership(row, platform: Platform(missing: true))
    }
    let windows = try normalizer.membership(row, platform: Platform())
    var desktop = fresh(p)
    let sample = Observation(
        version: .value("fixture", at: 1), displays: .value(ds, at: 1), placement: .value(spaces, at: 1),
        focus: .value(f.value!, at: 1), windows: .value(windows, at: 1))
    try apply(sample, 1, &desktop)
    let request = Request(.snapshot)
    let view = Registry.answer(request, desktop: desktop, health: Health(), origin: .finite, at: 2)
    try check(
        view.focus == slot(9) && view.quality == .verified && view.windows?.count == 1
            && view.workspaces?.count == 23, "adapter parity")
    try check(view.banks?.map(\.state) == ["matched", "fallback"], "fallback")
    try check(view.workspaces?.filter { $0.kind == .internalCandidate }.count == 2, "stash classification")
    let data = try Wire.encode(view)
    try check(!String(decoding: data, as: UTF8.self).contains("test-secret"), "private name disclosure")
    let decoded = try JSONDecoder().decode(Reply.self, from: data)
    try check(view.text == decoded.text, "text JSON parity")
    let filtered = try Request.parse(["snapshot", "--bank", "2"])
    let scoped = Registry.answer(filtered, desktop: desktop, health: Health(), origin: .finite, at: 2)
    try check(
        scoped.windows?.isEmpty == true && scoped.focus == nil && scoped.workspaces?.count == 10, "bank scope"
    )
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
