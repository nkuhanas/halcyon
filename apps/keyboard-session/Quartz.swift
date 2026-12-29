import ApplicationServices
import Carbon
import KeyboardPolicy

/// Device-dependent bits must agree with the aggregate flags. In particular
/// the two Option sides are distinct at the Moonlight boundary.
package enum QuartzKeys {
    private static let sides: [(KeyFlags, CGEventFlags, UInt64)] = [
        (.leftControl, .maskControl, 1), (.rightControl, .maskControl, 0x2000),
        (.leftShift, .maskShift, 2), (.rightShift, .maskShift, 4),
        (.leftCommand, .maskCommand, 8), (.rightCommand, .maskCommand, 16),
        (.leftOption, .maskAlternate, 32), (.rightOption, .maskAlternate, 64),
    ]

    package static func read(_ flags: CGEventFlags) -> KeyFlags {
        var result: KeyFlags = []
        for (side, _, bit) in sides where flags.rawValue & bit != 0 { result.insert(side) }
        if flags.contains(.maskCommand) && result.isDisjoint(with: [.leftCommand, .rightCommand]) {
            result.insert(.leftCommand)
        }
        if flags.contains(.maskAlternate) && result.isDisjoint(with: .options) { result.insert(.leftOption) }
        if flags.contains(.maskControl) && result.isDisjoint(with: [.leftControl, .rightControl]) {
            result.insert(.leftControl)
        }
        if flags.contains(.maskShift) && result.isDisjoint(with: .shifts) { result.insert(.leftShift) }
        // The system also sets secondaryFn on arrows and function keys.
        // Only a physical Fn transition is evidence of its modifier state.
        return result
    }

    package static func write(_ flags: KeyFlags, preserving prior: CGEventFlags, function: Bool) -> CGEventFlags {
        var raw = prior.rawValue & ~UInt64(0x009e207f)
        for (side, aggregate, bit) in sides where flags.contains(side) { raw |= bit | aggregate.rawValue }
        if flags.contains(.fn) || function { raw |= CGEventFlags.maskSecondaryFn.rawValue }
        return CGEventFlags(rawValue: raw)
    }

    /// Mutate the original event only. No event source, synthetic keystroke,
    /// Unicode conversion or repost. The input timestamp and drag survive.
    package static func apply(_ delivery: KeyDelivery, to event: CGEvent) -> Bool {
        switch delivery {
        case .consume, .bypass, .invoke: return false
        case .forward(let flags):
            let original = event.flags
            let next = write(flags, preserving: original, function: original.contains(.maskSecondaryFn))
            if next != original { event.flags = next }
        case .replace(let key, let flags):
            let modifier = !key.modifier.isEmpty
            if modifier { event.type = .flagsChanged }
            event.setIntegerValueField(.keyboardEventKeycode, value: Int64(key.code))
            event.flags = write(flags, preserving: event.flags,
                                function: !modifier && event.flags.contains(.maskSecondaryFn))
        }
        return true
    }
}

@MainActor final class KeyFilter {
    private static let mask: CGEventMask = [
        CGEventType.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .leftMouseDragged, .leftMouseUp,
        .rightMouseDown, .rightMouseDragged, .rightMouseUp, .otherMouseDown, .otherMouseDragged, .otherMouseUp
    ].reduce(0) { $0 | (CGEventMask(1) << $1.rawValue) }
    private var source: CFRunLoopSource?
    private var tap: CFMachPort?
    private var hardware: [UInt64: KeyService] = [:]
    private let sender: (CGEvent) -> UInt64?
    private var secure = false
    private var paused = false
    private(set) var engine: Keyboard
    var app: ApplicationMatch = .other
    /// The keyboard used last. Two keyboards can send the same chord for different actions.
    private(set) var device: KeyDevice?
    var action: ((KeyAction) -> Void)?
    var filePaste: (() -> Bool)?
    var disarmed: (() -> Void)?
    var stopRequested: ((Bool) -> Void)?

    init(_ plan: KeyPlan, sender: @escaping (CGEvent) -> UInt64?) {
        engine = Keyboard(plan)
        self.sender = sender
    }

    static func preflight() -> Bool {
        guard AXIsProcessTrusted(), let tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: mask, callback: { _, _, event, _ in
                Unmanaged.passUnretained(event)
            }, userInfo: nil) else { return false }
        CFMachPortInvalidate(tap)
        return true
    }

    func install() -> Bool {
        guard AXIsProcessTrusted(), let tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: Self.mask,
            callback: { _, type, event, raw in
                guard let raw else { return Unmanaged.passUnretained(event) }
                let pass = MainActor.assumeIsolated {
                    Unmanaged<KeyFilter>.fromOpaque(raw).takeUnretainedValue().filter(type, event)
                }
                return pass ? Unmanaged.passUnretained(event) : nil
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(nil, tap, -1) else { return false }
        self.tap = tap
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return CGEvent.tapIsEnabled(tap: tap)
    }

    func configure(_ services: [KeyService]) {
        let devices = Dictionary(uniqueKeysWithValues: services.map { ($0.sender, $0) })
        for (id, old) in hardware where devices[id] != old { engine.detach(id) }
        hardware = devices
        paused = false
    }

    func changePlan(_ plan: KeyPlan) {
        let prior = engine
        engine = Keyboard(plan)
        engine.stream(active: prior.streaming, remote: prior.remote)
        engine.files(armed: prior.armed)
    }

    func stream(active: Bool, remote: Bool) { engine.stream(active: active, remote: remote) }
    func arm(_ value: Bool) { engine.files(armed: value) }

    func stop() {
        paused = true
        engine.reset()
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
        hardware.removeAll()
    }

    private func interrupt(_ emergency: Bool) {
        paused = true
        engine.reset()
        DispatchQueue.main.async { [weak self] in self?.stopRequested?(emergency) }
    }

    private func filter(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            interrupt(false)
            return true
        }
        guard !paused, !hardware.isEmpty else { return true }
        let protected = IsSecureEventInputEnabled()
        if protected != secure {
            secure = protected
            engine.reset()
        }
        if type == .keyDown || type == .flagsChanged, let id = sender(event), let keyboard = hardware[id] {
            self.device = keyboard.device
        }
        guard !protected else { return true }
        let key: PhysicalKey
        let phase: KeyPhase
        let source: UInt64
        let device: KeyDevice?
        var raw = QuartzKeys.read(event.flags)
        switch type {
        case .keyDown, .keyUp, .flagsChanged:
            guard let id = sender(event), let keyboard = hardware[id],
                  let code = UInt16(exactly: event.getIntegerValueField(.keyboardEventKeycode)) else { return true }
            key = keyboard.key(code: code)
            source = id
            device = keyboard.device
            if type == .flagsChanged {
                guard !key.modifier.isEmpty else { return true }
                if key == .fn, event.flags.contains(.maskSecondaryFn) { raw.insert(.fn) }
                phase = raw.contains(key.modifier) ? .down : .up
            } else {
                phase = type == .keyUp ? .up : (event.getIntegerValueField(.keyboardEventAutorepeat) != 0 ? .repeated : .down)
            }
        default:
            // A keyboard layer applies to clicks on any pointing device.
            // Latch the same modifier combination through drag and release.
            guard let button = UInt16(exactly: event.getIntegerValueField(.mouseEventButtonNumber)),
                  button < 5 else { return true }
            source = 0
            device = nil
            key = .button(button + 1)
            switch type {
            case .leftMouseDown, .rightMouseDown, .otherMouseDown: phase = .down
            case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged: phase = .drag
            case .leftMouseUp, .rightMouseUp, .otherMouseUp: phase = .up
            default: return true
            }
        }
        let armed = engine.armed
        let result = engine.input(key, phase, source: source, device: device, flags: raw, app: app)
        if result == .invoke(.utility(.pasteFiles)) {
            let panel = filePaste?() == true
            return QuartzKeys.apply(engine.filePaste(key, source: source, panel: panel), to: event)
        }
        if armed && !engine.armed { disarmed?() }
        if case .bypass = result { interrupt(true) }
        if case .invoke(let route) = result { action?(route) }
        return QuartzKeys.apply(result, to: event)
    }
}
