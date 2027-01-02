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
        // As this keyboard sends them: Windows as Option, Alt as Control.
        let win = side + "Option", alt = side + "Control"
        let option = key(win).modifier, control = key(alt).modifier
        send(win, .down, option, .forward(option), device: id)
        send("7", .down, option, .invoke(.desktop("workspace.17")), device: id)
        send(win, .up, [], .forward([]), device: id)
        send("7", .up, [], .consume, device: id)
        send(alt, .down, control, .consume, device: id)
        send("7", .down, control, .invoke(.desktop("workspace.7")), device: id)
        send("7", .up, control, .consume, device: id)
        send(alt, .up, [], .consume, device: id)
        require(engine.heldCount == 0 && engine.visible([]).isEmpty, "external modifiers released")
    }
    send("leftControl", .down, .leftControl, .consume, device: id)
    send("7", .down, [.leftControl,.rightShift], .invoke(.desktop("send.7")), device: id)
    send("leftControl", .up, [], .consume)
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
    send("leftCommand", .down, .leftCommand, .consume, device: id, source: 9)
    send("fn", .up, [], .consume)
    send("v", .down, [.leftCommand, .leftShift], .forward([.leftControl, .leftShift]), app: console)
    send("v", .up, [], .forward([.leftControl, .leftShift]))
    send("left", .down, [.leftCommand,.rightShift], .forward([.leftOption,.rightShift]))
    send("left", .repeated, .leftCommand, .forward([.leftOption,.rightShift]))
    send("left", .up, [], .forward([.leftOption,.rightShift]), app: console)
    engine.files(armed: true)
    send("v", .down, .leftCommand, .invoke(.utility(.pasteFiles)), app: web)
    send("v", .repeated, .leftCommand, .consume, app: web)
    send("v", .up, .leftCommand, .consume)
    send("v", .down, .leftCommand, .forward(.leftCommand), app: web)
    send("v", .up, .leftCommand, .forward(.leftCommand), app: web)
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
    let seven = key("7"), command: KeyFlags = .leftCommand
    let own = engine.systemChords(device: nil, app: .other), other = engine.systemChords(device: external, app: .other)
    require(own[SystemChord(seven, command)] == .desktop("workspace.7"), "built-in keyboard")
    require(other[SystemChord(seven, .leftControl)] == .desktop("workspace.7") && other[SystemChord(seven, command)] == nil,
            "a keyboard that sends Alt as Control, and Control as Command, which stays with the field")
    require(other[SystemChord(seven, [.leftControl, .leftShift])] == .desktop("send.7"), "with Shift")
    require(!own.merging(other) { first, _ in first }.keys.contains { $0.flags.isDisjoint(with: [.leftCommand, .leftControl]) }, "macOS holds back Option and Shift alone")
    require(Set(own.keys.map(\.key)) == [seven], "ordinary typing, Caps chords, file paste and passed keys stay out")
    let stream = plan.match(bundle: "org.test.remote")
    engine.stream(active: true, remote: true)
    require(engine.systemChords(device: nil, app: stream).isEmpty, "nothing is taken from a stream that owns the keys")
    require(engine.heldCount == 0, "asking presses nothing")
    print("PASS · chords in password fields, by keyboard")
}

/// A keyboard whose modifiers are moved below every app must act as one that has those keys.
func checkSentModifiers() throws {
    func sent(_ rules: String) throws -> [String: String] {
        let text = fixture.replacing(/"normalize":\{[^}]*\}/, with: "\"normalize\":{\(rules)}")
        let map = try KeyboardMap.decode(Data(text.utf8)).devices[0].sent
        return Dictionary(uniqueKeysWithValues: map.map { ($0.key.name, $0.value.name) })
    }
    let one = try sent(#""leftControl":"f18""#), clash = try sent(#""leftOption":"leftCommand""#)
    require(one == ["leftControl": "leftCommand", "leftCommand": "leftControl"], "the key in the way moves too")
    require(clash.isEmpty, "two keys for one role stay as they are")
    let plan = try compiled(), id = KeyDevice(vendor: 101, product: 202), map = try KeyboardMap.decode(Data(fixture.utf8)).devices[0]
    require(map.sent.count == 6 && Set(map.sent.keys) == Set(map.sent.values), "each key sends one of the same six")
    let modifiers = ["leftControl", "leftOption", "leftCommand", "rightControl", "rightOption", "rightCommand", "leftShift", "caps"].map(key)
    let ordinary = ["7", "x", "v", "c", "a", "b", "s", "left", "home", "t"].map(key)
    let apps = [ApplicationMatch.other] + ["org.test.remote", "org.test.console", "org.test.browser.beta"].map { plan.match(bundle: $0) }
    var moved = Keyboard(plan), plain = Keyboard(plan), down: [PhysicalKey] = [], app = apps[0], source = SystemRandomNumberGenerator()
    func role(_ key: PhysicalKey) -> PhysicalKey { map.normalize[key.name] ?? key }
    func outcome(_ key: PhysicalKey, _ delivery: KeyDelivery, _ phase: KeyPhase) -> (PhysicalKey?, KeyFlags, KeyAction?) {
        switch delivery {
        // A release without a latch reports what is held then, on any keyboard.
        case .forward(let flags): (key, phase == .up ? [] : flags, nil)
        case .replace(let other, let flags): (other, phase == .up ? [] : flags, nil)
        case .invoke(let action): (nil, [], action)
        case .consume, .bypass: (nil, [], nil)
        }
    }
    for _ in 0..<20_000 {
        if Int.random(in: 0..<50, using: &source) == 0 {
            app = apps.randomElement(using: &source) ?? .other
            let on = Bool.random(using: &source), remote = Bool.random(using: &source)
            moved.stream(active: on, remote: remote); plain.stream(active: on, remote: remote)
        }
        var phase = KeyPhase.down, press = (Bool.random(using: &source) ? modifiers : ordinary).randomElement(using: &source) ?? .caps
        if down.count > 3 || down.contains(press) { phase = .up; press = down.randomElement(using: &source) ?? press }
        if phase == .down { down.append(press) } else { down.removeAll { $0 == press } }
        let raw = down.reduce(into: KeyFlags()) { $0.formUnion((map.sent[$1] ?? $1).modifier) }
        let ideal = down.reduce(into: KeyFlags()) { $0.formUnion(role($1).modifier) }
        // Both Control keys stand for one F18, so the sides are kept apart as two keyboards.
        let arrives = map.sent[press] ?? press, side: UInt64 = press.name.hasPrefix("right") ? 2 : 1
        let got = outcome(arrives, moved.input(arrives, phase, source: side, device: id, flags: raw, app: app), phase)
        let want = outcome(role(press), plain.input(role(press), phase, source: side, flags: ideal, app: app), phase)
        require(got == want, "\(press.name) \(phase) with \(down.map(\.name)): \(got), not \(want)")
    }
    print("PASS · 20,000 random steps with moved modifiers")
}

/// A game can need the key that holds a chord layer. It then does both there, and nothing changes elsewhere.
func checkSharedLayer() throws {
    func source(_ add: String) -> String {
        fixture.replacingOccurrences(of: #""game":["#, with: #""shooter":["org.test.shooter"], "game":["#)
            .replacingOccurrences(of: #"{"keys":["leftCommand","rightCommand"], "allow":["any"], "emit":"hold.alt"}"#, with: #"""
            {"keys":["leftCommand","rightCommand"], "allow":["any"], "only":["shooter"], "emit":"hold.alt", "add":[\#(add)]},
            {"keys":["w"], "allow":["any"], "active":["alt"], "only":["shooter"], "emit":"pass"},
            {"keys":["leftCommand","rightCommand"], "allow":["any"], "emit":"hold.alt"}
            """#)
    }
    let plan = try compiled(source(#""leftOption""#)), external = KeyDevice(vendor: 101, product: 202)
    let game = plan.match(bundle: "org.test.shooter"), option = key("leftOption"), held: KeyFlags = .leftOption
    for (device, alt) in [(nil, key("leftCommand")), (external, key("leftControl"))] as [(KeyDevice?, PhysicalKey)] {
        var engine = Keyboard(plan)
        func send(_ key: PhysicalKey, _ phase: KeyPhase, _ flags: KeyFlags, _ app: ApplicationMatch) -> KeyDelivery {
            engine.input(key, phase, source: 1, device: device, flags: flags, app: app)
        }
        let raw = alt.modifier, shift = key("leftShift"), seven = key("7"), w = key("w")
        require(send(alt, .down, raw, game) == .replace(option, held), "the game gets the key")
        require(send(w, .down, raw, game) == .forward(held) && send(w, .repeated, raw, game) == .forward(held)
            && send(w, .up, raw, game) == .forward(held), "and ordinary keys with it")
        require(send(shift, .down, raw.union(.leftShift), game) == .forward([.leftShift, .leftOption])
            && send(shift, .up, raw, game) == .forward(held), "and other modifiers with it")
        require(send(seven, .down, raw, game) == .invoke(.desktop("workspace.7")), "chords see the layer, not the sent key")
        require(send(seven, .up, raw, .other) == .consume, "the chord ends elsewhere")
        require(send(seven, .down, raw, .other) == .invoke(.desktop("workspace.7")) && send(seven, .up, raw, .other) == .consume,
                "the next chord works before the key is released")
        require(send(key("a"), .down, raw, .other) == .forward(held) && send(key("a"), .up, raw, .other) == .forward(held),
                "another app's own rules still add what they add")
        require(send(shift, .down, raw.union(.leftShift), .other) == .forward(.leftShift), "another app does not get the key")
        require(send(shift, .up, raw, .other) == .forward([]) && send(alt, .up, [], .other) == .replace(option, []), "release")
        require(send(alt, .down, raw, .other) == .consume && send(w, .down, raw, game) == .forward([])
            && send(w, .up, raw, game) == .forward([]) && send(alt, .up, [], game) == .consume, "held since before the game")
        require(engine.heldCount == 0 && engine.visible([]).isEmpty, "nothing is left held")
    }
    var both = Keyboard(plan)
    let left = key("leftCommand"), right = key("rightCommand")
    _ = both.input(left, .down, source: 1, flags: left.modifier, app: game)
    _ = both.input(right, .down, source: 1, flags: [.leftCommand, .rightCommand], app: game)
    require(both.input(left, .up, source: 1, flags: right.modifier, app: game) == .replace(option, held), "the other side still holds it")
    require(both.input(right, .up, source: 1, flags: [], app: game) == .replace(option, []), "both released")
    do {
        _ = try compiled(source(#""leftOption","leftShift""#))
        require(false, "a layer sends one key")
    } catch is KeyIssue {}
    print("PASS · a layer key that an app also receives")
}
