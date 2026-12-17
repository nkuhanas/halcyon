import AppKit
import Darwin
import DesktopProfile
import Foundation
import PointerPolicy
import PointerSession

let rules = [
    PointerRule(device: .init(.usbMouse, 3, 5), name: "Studio mouse",
                tuning: .init(speed: 30, acceleration: 0, reverseVertical: true)),
    PointerRule(device: .init(.usbMouse, 7, 13), name: "Travel mouse",
                tuning: .init(speed: 35, acceleration: 0, reverseVertical: true)),
    PointerRule(device: .init(.builtInTrackpad, 0, 0), name: "Trackpad",
                tuning: .init(acceleration: 100))
]

func check(_ ok: Bool, _ message: String, line: Int = #line) {
    guard ok else {
        FileHandle.standardError.write(Data("FAIL \(line) · \(message)\n".utf8))
        exit(1)
    }
}

private final class Fixture: PointerPort {
    var values: [UInt64: [PointerProperty: Int32]] = [:]
    var sent: [PointerProperty] = []
    var denied: PointerProperty?
    var ignored = false
    var fence = false
    var interrupted = false
    func read(_ property: PointerProperty, on target: PointerAttachment) -> Int32? {
        values[target.service]?[property]
    }
    func write(_ property: PointerProperty, _ value: Int32, on target: PointerAttachment) -> Bool {
        sent.append(property)
        if interrupted { fence = true }
        if property == denied { return false }
        if !ignored { values[target.service, default: [:]][property] = value }
        return true
    }
}

func policies() throws {
    let type = "HIDTrackpadAcceleration"
    let cached: NSDictionary = ["CachedProperties": [type: 65536]]
    check(ServiceReadback.configuredTrackpad(cached) == 65536, "per-device setting")
    check(ServiceReadback.configuredTrackpad(["CachedProperties": [type: true]]) == nil, "mistyped trackpad")
    let plugin: NSDictionary = ["Class": "IOHIDPointerScrollFilter", "HIDPointerAccelerationType": type,
                                "PointerAccelerationValue": 65536]
    let record: NSDictionary = ["IORegistryEntryID": 23, "ServiceFilterDebug": [["plugin": plugin]]]
    let observed = ServiceReadback.applied
    check(observed(23, type, [record]) == 65536, "active filter")
    check(observed(23, type, [record, record]) == nil && observed(24, type, [record]) == nil, "registry collision")
    check(observed(23, "HIDMouseAcceleration", [record]) == nil, "wrong acceleration class")
    check(observed(23, type, [cached]) == nil, "cache is not independent evidence")
    let kind = PointerAttachment.kind
    check(kind(false, false, "USB", "HIDMouseAcceleration") == .usbMouse, "physical receiver")
    check(kind(false, false, "Bluetooth Low Energy", "HIDMouseAcceleration") == .bluetoothMouse, "BLE")
    check(kind(true, true, "FIFO", "HIDTrackpadAcceleration") == .builtInTrackpad, "internal trackpad")
    check(kind(false, true, "Bluetooth", "HIDTrackpadAcceleration") == nil, "external trackpad")
    check(kind(false, false, nil, "HIDMouseAcceleration") == nil, "no transport")
    check(kind(false, false, "Virtual", "HIDMouseAcceleration") == nil, "virtual mouse")
    check(kind(true, false, "USB", "HIDMouseAcceleration") == nil, "built-in mismatch")
    let preferences = try PointerPreferences(profile: "studio", rules: rules)
    let mice = rules.enumerated().map { PointerAttachment($1.device, service: UInt64($0 + 1)) }
    let unknown = PointerAttachment(.init(.bluetoothMouse, 3, 5), service: 8)
    func run(_ inventory: [PointerAttachment], _ port: Fixture) -> PointerPolicy {
        PointerPolicy(preferences: preferences, inventory: inventory, port: port, current: { !port.fence })
    }
    let lane = Fixture()
    lane.values = [1: [.linear: 1, .mouseAcceleration: 0]]
    let initial = run([unknown] + mice, lane)
    check(initial.reverse == [1, 2] && initial.states == [.verified, .verified, .verified], "three device join")
    check(lane.values[1] == [.linear: 0, .mouseAcceleration: 0, .resolution: 8107546] &&
          lane.values[2] == [.mouseAcceleration: 0, .resolution: 7053201] &&
          lane.values[3] == [.trackpadAcceleration: 65536] && lane.values[8] == nil, "calibration")
    check(lane.sent == [.linear, .resolution, .mouseAcceleration, .resolution, .mouseAcceleration,
                        .trackpadAcceleration], "apply in dependency order")
    lane.sent = []
    check(initial == run(mice.reversed(), lane) && lane.sent.isEmpty, "no repeated confirmed writes")
    let collision = run(mice + [.init(mice[0].device, service: 87)], lane)
    check(collision.states.first == .ambiguous && collision.reverse == [2] && lane.sent.isEmpty, "same model")
    let alias = run([mice[0], .init(mice[1].device, service: 1)], lane)
    check(alias.reverse.isEmpty && alias.states == [.ambiguous, .ambiguous, .offline], "service collision")
    check(run([], lane).reverse.isEmpty, "detach")
    check(run([.init(mice[0].device, service: 11)], lane).reverse == [11], "reconnect with new identity")
    let cut = Fixture()
    cut.interrupted = true
    let paused = run(mice, cut)
    check(paused.reverse.isEmpty && paused.states == [.paused, .paused, .paused] && cut.sent.count == 1, "fence")
    let ignored = Fixture()
    ignored.ignored = true
    check(run(mice, ignored).states.allSatisfy { $0 == .unconfirmed }, "readback beats transport")
    let denied = Fixture()
    denied.denied = .resolution
    check(run(mice, denied).states == [.refused, .refused, .verified], "partial failure isolation")
    check(!PointerRule.valid(rules + rules) && !PointerRule.valid([.init(device: rules[2].device,
        name: "Pad", tuning: .init(acceleration: 100, reverseVertical: true))]), "deny duplicates and pad wheel")
    check(!PointerTuning(speed: 101, acceleration: 0).valid(for: mice[0].device)
          && !PointerTuning(speed: 20, acceleration: -1).valid(for: mice[1].device), "bounds")
    print("PASS · two mice, independent trackpad, fixed-point calibration, overlap, detach, fencing and readback")
}

func profileStore() throws {
    let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = PointerStore(folder: folder)
    let lease = try store.claim()
    defer { close(lease) }
    check((try? store.claim()) == nil, "single authority")
    let base = try store.read("studio", defaults: rules)
    var draft = base
    try draft.edit(1, .init(speed: 43, acceleration: 0))
    let applied = try store.save(draft)
    check(applied.values == draft.values && applied.revision != base.revision, "published")
    check((try? store.save(base)) == nil, "stale editor rejected")
    check(try store.read("another", defaults: rules).values == base.values, "profile isolated")
    check(try store.read("studio", defaults: rules.reversed()).values == draft.values.reversed(), "order independent")
    var changed = rules
    changed[1] = .init(device: rules[1].device, name: "Travel mouse", tuning: .init(speed: 65, acceleration: 0))
    check(try store.read("studio", defaults: changed).values[1].speed == 65, "changed default supersedes override")
    check((try? store.read("../../bad", defaults: rules)) == nil, "invalid profile")
    let info = PointerStatus(profile: "example", settings: "", states: [.paused], wheel: .inactive)
    try store.publish(info)
    check(store.status() == info, "process lifetime receipt")
    let path = folder.appendingPathComponent("preferences-studio.json")
    let link = folder.appendingPathComponent("preferences-link.json")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: path)
    check((try? store.read("link", defaults: rules)) == nil, "symlink refused")
    try Data("{".utf8).write(to: path)
    check((try? store.read("studio", defaults: rules)) == nil, "torn preference rejected")
    print("PASS · two private profiles, safe storage, competing editors and live process receipts")
}

func scrollEvents(benchmark: Bool) {
    // Memory only. Never post a CGEvent or attach a tap.
    guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2,
                              wheel1: 3, wheel2: -2, wheel3: 0) else { check(false, "event"); return }
    let ids: Set<UInt64> = [1, 2]
    func fields(_ vertical: Bool) -> [Double] {
        let keys: [CGEventField] = vertical
            ? [.scrollWheelEventDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventPointDeltaAxis1]
            : [.scrollWheelEventDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2, .scrollWheelEventPointDeltaAxis2]
        return keys.map { event.getDoubleValueField($0) }
    }
    event.flags = .maskShift
    let h = fields(false), v = fields(true)
    for id: UInt64? in [nil, 0, 4, UInt64.max] {
        check(!Wheel.transform(event, sender: id, matching: ids) && fields(true) == v, "unknown sender")
    }
    for field: CGEventField in [.scrollWheelEventScrollPhase, .scrollWheelEventMomentumPhase] {
        event.setIntegerValueField(field, value: 1)
        check(!Wheel.transform(event, sender: 1, matching: ids) && fields(true) == v, "gesture")
        event.setIntegerValueField(field, value: 0)
    }
    check(Wheel.transform(event, sender: 1, matching: ids) && fields(true) == v.map(-)
          && fields(false) == h && event.flags == .maskShift, "invert vertical only")
    check(Wheel.transform(event, sender: 2, matching: ids) && fields(true) == v, "second receiver")
    if !benchmark { print("PASS · local Quartz event fields, modifiers, unknown source and gesture passthrough"); return }
    for _ in 0..<1000 { Wheel.transform(event, sender: 1, matching: ids) }
    // The M5 clock advances in increments of about 42 ns. Measure
    // whole batches instead of claiming a zero per-event median.
    var times: [UInt64] = []
    times.reserveCapacity(500)
    var changed = 0
    for _ in 0..<500 {
        let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        for i in 0..<100 {
            if Wheel.transform(event, sender: i % 5 == 0 ? 9 : 1, matching: ids) { changed += 1 }
        }
        times.append(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start)
    }
    check(changed == 40_000 && fields(true) == v && fields(false) == h, "lossless benchmark")
    times.sort()
    print("{\"total\":50000,\"reversed\":40000,\"batch\":100,\"p50BatchNS\":\(times[249])," +
          "\"p95BatchNS\":\(times[474]),\"p99BatchNS\":\(times[494]),\"maxBatchNS\":\(times[499])}")
}
