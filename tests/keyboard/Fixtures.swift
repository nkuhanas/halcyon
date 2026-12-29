import Foundation
import KeyboardPolicy

let fixture = #"""
{
  "version": 1,
  "devices": [
    {"id":{"vendor":101,"product":202},"normalize":{
      "leftControl":"f18","leftOption":"leftCommand","leftCommand":"leftOption",
      "rightControl":"f18","rightOption":"rightCommand","rightCommand":"rightOption"
    }}
  ],
  "applications": {
    "console": ["org.test.console"],
    "web": ["org.test.browser*"],
    "stream":["org.test.remote"],
    "game":["~/Apps/test/*/bin/play"]
  },
  "rules": [
    {"keys":["caps"], "require":["rightShift"], "allow":["any"], "emit":"toggleCaps"},
    {"keys":["x"], "active":["alt","stream"], "inactive":["remote"], "only":["stream"], "emit":"stream.remote"},
    {"keys":["x"], "require":["leftOption"], "active":["remote","stream"], "only":["stream"], "emit":"stream.local"},
    {"keys":["leftCommand"], "active":["remote","stream"], "only":["stream"], "emit":"key.leftOption"},
    {"keys":["caps","leftOption"], "active":["remote","stream"], "only":["stream"], "emit":"key.rightOption"},
    {"keys":["fn","f18"], "active":["remote","stream"], "only":["stream"], "emit":"key.leftControl"},
    {"keys":["*"], "allow":["any"], "active":["remote","stream"], "only":["stream"], "emit":"pass"},
    {"keys":["f18","fn"], "only":["game"], "allow":["any"], "emit":"key.leftControl"},
    {"keys":["f18","fn"], "allow":["any"], "emit":"hold.control"},
    {"keys":["leftCommand","rightCommand"], "allow":["any"], "emit":"hold.alt"},
    {"keys":["caps"], "allow":["any"], "emit":"hold.superKey"},
    {"keys":["leftShift","rightShift","leftOption","rightOption"], "allow":["any"], "emit":"pass"},
    {"keys":["7"], "active":["alt"], "emit":"wm.workspace.7"},
    {"keys":["7"], "active":["alt"], "require":["shift"], "emit":"wm.send.7"},
    {"keys":["7"], "active":["superKey"], "emit":"wm.workspace.17"},
    {"keys":["7"], "require":["option"], "emit":"wm.workspace.17"},
    {"keys":["button1"], "active":["superKey"], "allow":["any"], "emit":"pass", "add":["leftCommand","leftControl"]},
    {"keys":["s"], "active":["superKey"], "emit":"capture.still"},
    {"keys":["*"], "allow":["any"], "active":["superKey"], "emit":"block"},
    {"keys":["*"], "allow":["any"], "active":["stream"], "only":["stream"], "inactive":["remote"], "emit":"block"},
    {"keys":["v"], "active":["control","files"], "only":["web"], "emit":"pasteFiles", "disarm":true},
    {"keys":["c","v","t"], "active":["control"], "only":["console"], "allow":["any"], "emit":"pass","add":["leftControl"]},
    {"keys":["left"], "allow":["shift"], "outside":["console","stream"], "active":["control"], "emit":"pass","add":["leftOption"]},
    {"keys":["home"], "allow":["shift"], "outside":["console"], "emit":"key.left","add":["leftCommand"]},
    {"keys":["c"], "active":["control"], "allow":["any"], "emit":"pass","add":["leftCommand"], "disarm":true},
    {"keys":["a","v","x","t"], "active":["control"], "allow":["any"], "emit":"pass","add":["leftCommand"]},
    {"keys":["a","b"], "active":["alt"], "allow":["any"], "emit":"pass","add":["leftOption"]},
    {"keys":["*"], "allow":["any"], "active":["alt"], "emit":"block"}
  ]
}
"""#

let routes: Set<String> = ["workspace.7", "send.7", "workspace.17"]
func compiled(_ source: String = fixture) throws -> KeyPlan {
    try KeyPlan(KeyboardMap.decode(Data(source.utf8)), routes: routes)
}

func key(_ name: String) -> PhysicalKey {
    guard let value = PhysicalKey(name) else { fatalError("bad fixture key") }
    return value
}

func checkCompiler() throws {
    for (name, code) in [("a", 0), ("x", 7), ("c", 8), ("v", 9), ("o", 31), ("tab", 48), ("rightCommand", 54), ("caps", 57), ("fn", 63),
                         ("pad0", 82), ("f18", 79), ("f19", 80), ("f20", 90), ("f5", 96), ("f13", 105),
                         ("f16", 106), ("f1", 122), ("left", 123), ("up", 126)] {
        require(key(name).code == code && key(name).name == name, "macOS key table \(name)")
    }
    let map = try compiled()
    require(map.routes == routes, "all declared targets")
    require(map.match(bundle: "org.test.console.helper") == .other, "exact bundle")
    require(map.match(bundle: "org.test.browser.x") != .other, "prefix")
    for (before, after) in [("workspace.7","workspace.999"), ("wm.send.7","rm -rf /"),
                            ("\"version\": 1", "\"version\": 2"), ("active", "unexpected"),
                            ("rightShift","invented"), ("\"caps\"", "\"f24\""), ("\"product\":202","\"product\":0"),
                            ("\"disarm\":true","\"disarm\":false"), ("org.test.browser*", ".*foo?")] {
        do {
            _ = try compiled(fixture.replacingOccurrences(of: before, with: after))
            require(false, "invalid profile accepted")
        } catch is KeyIssue {}
    }
}

func checkEngine() throws {
    try checkCompiler()
    let plan = try compiled(), id = KeyDevice(vendor: 101, product: 202)
    let stream = plan.match(bundle: "org.test.remote"), console = plan.match(bundle: "org.test.console")
    let web = plan.match(bundle: "org.test.browser.beta")
    let game = plan.match(bundle: nil, homeRelativePath: "Apps/test/123/bin/play")
    var engine = Keyboard(plan)
    func send(_ name: String, _ phase: KeyPhase, _ raw: KeyFlags, _ expected: KeyDelivery,
              device: KeyDevice? = nil, source: UInt64 = 8, app: ApplicationMatch = .other) {
        let actual = engine.input(key(name), phase, source: source, device: device, flags: raw, app: app)
        require(actual == expected, "\(name) \(phase) expected \(expected) got \(actual)")
    }
    send("caps", .down, [], .consume)
    send("7", .down, [], .invoke(.desktop("workspace.17")))
    send("7", .repeated, [], .consume)
    send("caps", .up, [], .consume)
    send("7", .up, [], .consume)
    send("7", .repeated, [], .forward([]))
    for side in ["left", "right"] {
        let win = side + "Command", alt = side + "Option"
        let mod = key(win).modifier, option = key(alt).modifier
        send(win, .down, mod, .replace(key(alt), option), device: id)
        send("7", .down, mod, .invoke(.desktop("workspace.17")), device: id)
        send(win, .up, [], .replace(key(alt), []), device: id)
        send("7", .up, [], .consume, device: id)
        send(alt, .down, option, .consume, device: id)
        send("7", .down, option, .invoke(.desktop("workspace.7")), device: id)
        send("7", .up, option, .consume, device: id)
        send(alt, .up, [], .consume, device: id)
        require(engine.heldCount == 0 && engine.visible([]).isEmpty, "external modifiers released")
    }
    send("leftOption", .down, .leftOption, .consume, device: id)
    send("7", .down, [.leftOption,.rightShift], .invoke(.desktop("send.7")), device: id)
    send("leftOption", .up, [], .consume)
    send("7", .up, [], .consume)
    send("7", .down, .rightOption, .invoke(.desktop("workspace.17")))
    send("7", .up, [], .consume)
    send("caps", .down, .rightShift, .invoke(.utility(.toggleCaps)))
    send("caps", .repeated, .rightShift, .consume)
    send("caps", .up, [], .consume)
    send("caps", .down, [], .consume)
    send("b", .down, [], .consume)
    send("media", .down, [], .forward([]))
    send("s", .down, [], .invoke(.capture(.still)))
    send("s", .up, [], .consume)
    send("button1", .down, [], .forward([.leftCommand, .leftControl]), source: 22)
    engine.detach(8)
    send("button1", .drag, [], .forward([.leftCommand, .leftControl]), source: 22)
    send("button1", .up, [], .forward([.leftCommand, .leftControl]), source: 22)
    require(engine.heldCount == 0, "detach releases only the matching sender")
    send("fn", .down, .fn, .consume)
    send("leftControl", .down, .leftControl, .consume, device: id, source: 9)
    send("fn", .up, [], .consume)
    send("v", .down, [.leftControl, .leftShift], .forward([.leftControl, .leftShift]), app: console)
    send("v", .up, [], .forward([.leftControl, .leftShift]))
    send("left", .down, [.leftControl,.rightShift], .forward([.leftOption,.rightShift]))
    send("left", .repeated, .leftControl, .forward([.leftOption,.rightShift]))
    send("left", .up, [], .forward([.leftOption,.rightShift]), app: console)
    engine.files(armed: true)
    send("v", .down, .leftControl, .invoke(.utility(.pasteFiles)), app: web)
    send("v", .repeated, .leftControl, .consume, app: web)
    send("v", .up, .leftControl, .consume)
    send("v", .down, .leftControl, .forward(.leftCommand), app: web)
    send("v", .up, .leftControl, .forward(.leftCommand), app: web)
    engine.detach(9)
    require(!engine.armed && engine.heldCount == 0, "file paste consumes armed selection")
    send("home", .down, [], .replace(key("left"), .leftCommand))
    send("home", .up, [], .replace(key("left"), .leftCommand), app: console)
    send("fn", .down, .fn, .replace(key("leftControl"), .leftControl), app: game)
    send("fn", .up, [], .replace(key("leftControl"), []))
    engine.stream(active: true, remote: true)
    send("caps", .down, [], .replace(key("rightOption"), .rightOption), app: stream)
    send("7", .down, [], .forward(.rightOption), app: stream)
    send("7", .up, [], .forward(.rightOption), app: stream)
    send("caps", .up, [], .replace(key("rightOption"), []))
    send("leftCommand", .down, .leftCommand, .replace(key("leftOption"), .leftOption), app: stream)
    send("x", .down, .leftCommand, .invoke(.stream(remote: false)), app: stream)
    send("x", .repeated, .leftCommand, .consume, app: stream)
    send("x", .up, .leftCommand, .consume, app: stream)
    send("leftCommand", .up, [], .replace(key("leftOption"), []), app: stream)
    send("v", .down, [], .consume, app: stream)
    send("v", .up, [], .consume)
    send("leftCommand", .down, .leftCommand, .consume, app: stream)
    send("7", .down, .leftCommand, .invoke(.desktop("workspace.7")), app: stream)
    send("7", .up, .leftCommand, .consume, app: stream)
    send("x", .down, .leftCommand, .invoke(.stream(remote: true)), app: stream)
    send("x", .up, .leftCommand, .consume, app: stream)
    send("leftCommand", .up, [], .consume, app: stream)
    require(engine.remote && engine.heldCount == 0, "both stream directions")
    send("escape", .down, .shifts, .bypass)
    send("caps", .down, [], .forward([]))
    require(engine.suspended, "emergency chord")
    print("PASS · exact devices, exceptions, precedence, holds, detach, stream, clipboard, bypass")
}

/// Password fields hide keys from the filter, so these are registered with macOS for the keyboard in use.
func checkSystemChords() throws {
    let plan = try compiled(), external = KeyDevice(vendor: 101, product: 202)
    var engine = Keyboard(plan)
    let seven = key("7"), option: KeyFlags = .leftOption, command: KeyFlags = .leftCommand
    let own = engine.systemChords(device: nil, app: .other), other = engine.systemChords(device: external, app: .other)
    require(own[SystemChord(seven, command)] == .desktop("workspace.7") && own[SystemChord(seven, option)] == .desktop("workspace.17"), "built-in keyboard")
    require(other[SystemChord(seven, option)] == .desktop("workspace.7") && other[SystemChord(seven, command)] == .desktop("workspace.17"), "the same chords, swapped by a device")
    require(other[SystemChord(seven, [option, .leftShift])] == .desktop("send.7"), "with Shift")
    require(Set(own.keys.map(\.key)) == [seven] && !own.keys.contains { $0.flags.isEmpty || $0.flags == .leftShift },
            "ordinary typing, Caps chords, file paste and passed keys stay out")
    let stream = plan.match(bundle: "org.test.remote")
    engine.stream(active: true, remote: true)
    require(engine.systemChords(device: nil, app: stream).isEmpty, "nothing is taken from a stream that owns the keys")
    require(engine.heldCount == 0, "asking presses nothing")
    print("PASS · chords in password fields, by keyboard")
}
