import ApplicationServices
import KeyboardPolicy
import KeyboardSession

private final class FakeBoard: KeyMappingPort {
    var list: [KeyService] = []
    var values: [UInt64: [[String: UInt64]]] = [:]
    var failAfterWrite = false
    var writes = 0

    func mapping(_ info: KeyService) throws -> [[String: UInt64]] { values[info.sender] ?? [] }

    func change(_ info: KeyService, from previous: [[String: UInt64]], to next: [[String: UInt64]]) throws {
        let old = try mapping(info)
        require(old == previous, "hardware compare before write")
        writes += 1
        values[info.sender] = next
        if failAfterWrite { throw KeyIssue.device }
    }
}

func checkMappings() throws {
    let external = KeyService(sender: 21, device: KeyDevice(vendor: 101, product: 204), integrated: false)
    let builtIn = KeyService(sender: 9, device: KeyDevice(vendor: 0, product: 0), integrated: true)
    require(external.key(code: 106) == .printScreen && builtIn.key(code: 106) == key("f16"), "print scope")
    require(builtIn.key(code: PhysicalKey.f19.code) == .caps, "caps physical role")
    let moved = KeyService(sender: 21, device: external.device, integrated: false, modifiers: [key("leftControl"): key("leftCommand")])
    require(moved.mapping == external.mapping + [["HIDKeyboardModifierMappingSrc": 0x7000000e0, "HIDKeyboardModifierMappingDst": 0x7000000e3]]
            && KeyService(sender: 9, device: builtIn.device, integrated: true, modifiers: moved.modifiers).mapping == builtIn.mapping,
            "moved modifiers, never on the built-in keyboard")
    let hardware = FakeBoard()
    hardware.list = [builtIn, external]
    var lease = KeyLease()
    try lease.reconcile(hardware)
    try lease.reconcile(hardware)
    require(hardware.writes == 2 && lease.owned.count == 2, "idempotent")
    hardware.list = [builtIn]
    try lease.reconcile(hardware)
    require(lease.owned == [builtIn] && hardware.writes == 2, "detach")
    let returned = KeyService(sender: 23, device: external.device, integrated: false)
    hardware.list.append(returned)
    try lease.reconcile(hardware)
    require(hardware.writes == 3 && lease.owned == [builtIn, returned], "reattachment")
    let other = [["foreign":UInt64(12)]]
    hardware.values[builtIn.sender] = other
    do { try lease.reconcile(hardware); require(false, "conflict") } catch KeyIssue.collision {}
    require(lease.release(hardware) && hardware.values[builtIn.sender] == other
            && hardware.values[returned.sender] == [], "bypass preserves external writes")
    hardware.list = [returned]
    hardware.failAfterWrite = true
    do { try lease.reconcile(hardware); require(false, "post-dispatch failure") } catch KeyIssue.device {}
    hardware.failAfterWrite = false
    require(lease.release(hardware) && hardware.values[returned.sender] == [], "uncertain installation drains")
    let stranger = FakeBoard()
    stranger.list = [external]
    stranger.values[external.sender] = external.mapping
    do { try lease.reconcile(stranger); require(false, "no implicit adoption") } catch KeyIssue.collision {}
    require(lease.release(stranger) && stranger.writes == 0, "left identical foreign table alone")
    var afterLoss = KeyLease(acknowledged: [builtIn, external, returned])
    stranger.list = [external, builtIn]
    stranger.values[builtIn.sender] = other
    require(afterLoss.release(stranger) && stranger.values[external.sender] == []
            && stranger.values[builtIn.sender] == other && stranger.writes == 1,
            "only acknowledged service and table survive helper death")
    let recycled = KeyService(sender: external.sender, device: KeyDevice(vendor: 101, product: 205), integrated: false)
    stranger.list = [recycled]
    stranger.values[recycled.sender] = recycled.mapping
    var stale = KeyLease(acknowledged: [external])
    require(stale.release(stranger) && stranger.writes == 1, "reused service ID is not a lease")
    print("PASS · empty-only service mapping, hotplug, partial failure, helper loss, conflict, conditional cleanup")
}

func checkQuartz() {
    for raw in UInt16(0)..<256 {
        let flags = KeyFlags(rawValue: raw)
        let original: CGEventFlags = [.maskAlphaShift, .maskNumericPad, .maskHelp]
        let output = QuartzKeys.write(flags, preserving: original, function: false)
        require(QuartzKeys.read(output) == flags && output.isSuperset(of: original), "modifier round trip")
    }
    guard let event = CGEvent(source: nil) else { fatalError("no local event") }
    event.type = .keyDown
    event.flags = [.maskSecondaryFn]
    let stamp = event.timestamp
    require(QuartzKeys.apply(.replace(key("rightOption"), .rightOption), to: event), "remote translation")
    require(event.type == .flagsChanged && event.getIntegerValueField(.keyboardEventKeycode) == 61
            && event.flags.contains(.maskAlternate) && !event.flags.contains(.maskSecondaryFn)
            && QuartzKeys.read(event.flags) == .rightOption && event.timestamp == stamp, "only translated fields")
    require(!QuartzKeys.apply(.invoke(.desktop("workspace.1")), to: event), "no outgoing desktop action")
    require(!QuartzKeys.apply(.consume, to: event), "no suppressed output")
    event.type = .leftMouseDragged
    require(QuartzKeys.apply(.forward([.leftControl, .leftCommand]), to: event)
            && event.type == .leftMouseDragged && event.flags.contains([.maskControl, .maskCommand]), "drag")
    print("PASS · all 256 sided Quartz modifier combinations, in-place events, no posting")
}
