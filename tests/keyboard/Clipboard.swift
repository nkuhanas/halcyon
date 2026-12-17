import KeyboardPolicy

/// No pasteboard access. "Armed" is an abstract, one-shot file-selection ticket.
func checkClipboard() throws {
    let plan = try compiled()
    let browser = plan.match(bundle: "org.test.browser")
    let terminal = plan.match(bundle: "org.test.console")
    let board = KeyDevice(vendor: 101, product: 202)
    for (role, hardware, raw) in [("f18", nil, KeyFlags()), ("fn", nil, .fn), ("leftControl", board, .leftControl),
                                  ("rightControl", board, .rightControl)] {
        var engine = Keyboard(plan)
        engine.stream(active: true, remote: false)
        func event(_ name: String, _ phase: KeyPhase, _ flags: KeyFlags, _ want: KeyDelivery,
                   in app: ApplicationMatch = .other) {
            let delivery = engine.input(key(name), phase, source: 1, device: hardware, flags: flags, app: app)
            require(delivery == want, "\(role) \(name) \(phase) expected \(want), got \(delivery)")
        }

        for armed in [false, true] {
            for _ in 0..<100 {
                engine.files(armed: armed)
                event(role, .down, raw, .consume)
                for position in ["a", "c", "c", "x", "v"] {
                    event(position, .down, raw, .forward(.leftCommand), in: browser)
                    event(position, .repeated, raw, .forward(.leftCommand), in: terminal)
                    event(position, .up, raw, .forward(.leftCommand), in: terminal)
                }
                event(role, .up, [], .consume)
                require(!engine.armed && engine.heldCount == 0, "copy invalidated prior selection")
                event(role, .down, raw, .consume)
                event("c", .down, raw, .forward(.leftCommand))
                event(role, .up, [], .consume)
                event("c", .up, [], .forward(.leftCommand))
                event("c", .down, [], .forward([]))
                event("c", .up, [], .forward([]))
            }
        }

        require(plan.permitsPicker(browser) && !plan.permitsPicker(terminal), "picker application scope")
        for open in [true, false] {
            engine.files(armed: true)
            event(role, .down, raw, .consume)
            event("v", .down, raw, .invoke(.utility(.pasteFiles)), in: browser)
            let target: KeyDelivery = .replace(key(open ? "g" : "v"), open ? [.leftCommand, .leftShift] : .leftCommand)
            require(engine.filePaste(key("v"), source: 999, panel: open) == .consume, "foreign source")
            require(engine.filePaste(key("v"), source: 1, panel: open) == target, "physical paste edge")
            require(engine.filePaste(key("v"), source: 1, panel: !open) == .consume, "already delivered")
            event("v", .repeated, raw, .consume, in: terminal)
            event(role, .up, [], .consume)
            event("v", .up, [], target, in: terminal)
            require(!engine.armed && engine.heldCount == 0, "armed once and paired")
        }

        // A physical new press is distinct from a repeat. A missed release
        // must never carry an earlier app's editing chord into ordinary typing.
        event(role, .down, raw, .consume)
        event("c", .down, raw, .forward(.leftControl), in: terminal)
        event(role, .up, [], .consume)
        event("c", .down, [], .forward([]), in: browser)
        event("c", .up, [], .forward([]))
        require(engine.heldCount == 0, "recovered without a stale modifier")
    }
    print("PASS · copy, cut, paste, file disarm, repeat, fast release and missing release")
}
