/// The only externally observable outcomes of a single physical transition.
/// A replacement modifies the current event. It does not generate a sequence.
package enum KeyDelivery: Equatable, Sendable {
    case forward(KeyFlags)
    case replace(PhysicalKey, KeyFlags)
    case consume
    case invoke(KeyAction)
    case bypass
}

package enum KeyPhase: Sendable { case down, up, repeated, drag }

/// State belongs to one serial input lane. No timers, application lookups,
/// transport or configuration reads. Only depressed positions survive a call.
package struct Keyboard: Sendable {
    private struct Press: Hashable, Sendable {
        let source: UInt64
        let key: PhysicalKey
    }

    private struct Held: Sendable {
        let behavior: Behavior
        let flags: KeyFlags
        let modifier: KeyFlags
        let layer: UInt8
        var fileKey: PhysicalKey?

        // Only an ordinary translation may be abandoned by a distinct
        // non-repeat press. A duplicated action edge must never dispatch twice.
        var editing: Bool {
            switch behavior {
            case .forward, .translate: modifier.isEmpty
            case .invoke, .hold, .suppress: false
            }
        }
    }

    package let plan: KeyPlan
    private var held: [Press: Held] = [:]
    private var physical: KeyFlags = []
    private var outgoing: KeyFlags = []
    /// Modifiers that held layers also send to the app they were pressed in. Rules never see these.
    private var companion: KeyFlags = []
    private var companionApp = ApplicationMatch.other
    private var layers: UInt8 = 0
    private var switches: UInt8 = 0
    package private(set) var suspended = false

    package init(_ plan: KeyPlan) { self.plan = plan }
    package var heldCount: Int { held.count }
    package var remote: Bool { switches & Layer.remote.bit != 0 }
    package var streaming: Bool { switches & Layer.stream.bit != 0 }
    package var armed: Bool { switches & Layer.files.bit != 0 }

    package mutating func stream(active: Bool, remote: Bool) {
        switches &= ~(Layer.stream.bit | Layer.remote.bit)
        if active {
            switches |= Layer.stream.bit
            if remote { switches |= Layer.remote.bit }
        }
    }

    /// Resolve a file-paste invocation against preflight, latching both
    /// edges of the same physical gesture. Never synthesize another event.
    package mutating func filePaste(_ key: PhysicalKey, source: UInt64, panel: Bool) -> KeyDelivery {
        let press = Press(source: source, key: key)
        guard held[press]?.behavior == .invoke(.utility(.pasteFiles)), held[press]?.fileKey == nil,
              let output = PhysicalKey(panel ? "g" : "v") else { return .consume }
        let flags: KeyFlags = panel ? [.leftCommand, .leftShift] : .leftCommand
        held[press] = Held(behavior: .invoke(.utility(.pasteFiles)), flags: flags, modifier: [],
                           layer: 0, fileKey: output)
        return .replace(output, flags)
    }

    package mutating func files(armed: Bool) {
        if armed { switches |= Layer.files.bit }
        else { switches &= ~Layer.files.bit }
    }

    /// Never infer a release from an app change. Drain the same translation
    /// even if the receiving app, selected layer or stream owner has changed.
    package mutating func detach(_ source: UInt64) {
        held = held.filter { $0.key.source != source }
        reconcile()
    }

    package mutating func reset() {
        held.removeAll(keepingCapacity: true)
        reconcile()
    }

    private mutating func reconcile() {
        physical = []
        outgoing = []
        companion = []
        layers = 0
        for (press, value) in held {
            physical.formUnion(press.key.modifier)
            if value.layer == 0 { outgoing.formUnion(value.modifier) } else { companion.formUnion(value.modifier) }
            layers |= value.layer
        }
    }

    package func visible(_ flags: KeyFlags) -> KeyFlags {
        flags.subtracting(physical).union(outgoing)
    }

    private func sent(_ flags: KeyFlags, to app: ApplicationMatch) -> KeyFlags {
        app == companionApp ? flags.union(companion) : flags
    }

    package mutating func input(_ key: PhysicalKey, _ phase: KeyPhase, source: UInt64, device: KeyDevice? = nil,
                                flags raw: KeyFlags, app: ApplicationMatch = .other) -> KeyDelivery {
        if suspended { return .forward(raw) }
        let press = Press(source: source, key: key)
        if phase == .down && key == .escape && raw.isSuperset(of: .shifts) {
            reset()
            suspended = true
            return .bypass
        }
        // A receiver change can swallow a key-up. A distinct non-repeat
        // press must not leak the previous app's modifier into normal text.
        let previous = held[press]
        if let prior = previous, phase != .down || !key.ordinary || !prior.editing {
            if phase == .up {
                held.removeValue(forKey: press)
                if !key.modifier.isEmpty || !prior.modifier.isEmpty || prior.layer != 0 { reconcile() }
            } else if !prior.modifier.isEmpty || prior.layer != 0 { return .consume }
            if let fileKey = prior.fileKey {
                return phase == .up ? .replace(fileKey, prior.flags) : .consume
            }
            switch prior.behavior {
            case .forward:
                return .forward(key.modifier.isEmpty ? prior.flags : sent(visible(raw), to: app))
            case .translate(let replacement):
                return .replace(replacement, prior.modifier.isEmpty ? prior.flags : sent(visible(raw), to: app))
            case .hold(_, let companion?): return .replace(companion, sent(visible(raw), to: app))
            case .suppress, .hold, .invoke: return .consume
            }
        }
        // Never manufacture an action from a repeat, unmatched up or drag.
        guard phase == .down else { return .forward(sent(visible(raw), to: app)) }
        if previous != nil { held.removeValue(forKey: press) }
        guard held.count < 64 else {
            reset()
            suspended = true
            return .bypass
        }
        let normalized = plan.normalize(key, device: device)
        let flags = visible(raw.subtracting(key.modifier))
        let rule = plan.resolve(normalized, flags: flags, layers: layers | switches, app: app)
        var behavior = rule?.behavior ?? .forward
        if behavior == .forward, normalized != key { behavior = .translate(normalized) }
        if rule?.disarm == true { files(armed: false) }
        let extras = sent(rule?.extras(flags) ?? flags, to: app)
        var modifier: KeyFlags = [], layer: UInt8 = 0
        switch behavior {
        case .forward: modifier = key.modifier
        case .translate(let result): modifier = result.modifier
        case .hold(let role, let companion):
            layer = role.bit
            modifier = companion?.modifier ?? []
        case .invoke(.stream(let remote)): stream(active: true, remote: remote)
        case .suppress, .invoke: break
        }

        // Ordinary typing does not create durable state or a per-key task.
        // Keep a latch for layered presses, transported actions and gestures.
        if behavior != .forward || !key.modifier.isEmpty || extras != raw || key.isButton || rule?.add.isEmpty == false {
            held[press] = Held(behavior: behavior, flags: extras, modifier: modifier, layer: layer)
            physical.formUnion(key.modifier)
            if layer == 0 { outgoing.formUnion(modifier) }
            else if !modifier.isEmpty { (companion, companionApp) = (companion.union(modifier), app) }
            layers |= layer
        }

        switch behavior {
        case .forward: return .forward(extras.union(modifier))
        case .translate(let result): return .replace(result, extras.union(modifier))
        case .hold(_, let companion?): return .replace(companion, sent(flags, to: app))
        case .suppress, .hold: return .consume
        case .invoke(let action): return .invoke(action)
        }
    }
}

/// A key with modifiers macOS itself knows, as a keyboard sends it before any rule applies.
package struct SystemChord: Hashable, Sendable {
    package let key: PhysicalKey, flags: KeyFlags
    package init(_ key: PhysicalKey, _ flags: KeyFlags) { (self.key, self.flags) = (key, flags) }
}

extension Keyboard {
    /// What each such chord does on this keyboard now, found by pressing it on a copy. Caps and Globe chords are
    /// absent: macOS does not see those keys as modifiers. So are chords of Option and Shift alone, which it holds back
    /// in a password field because they type characters.
    package func systemChords(device: KeyDevice?, app: ApplicationMatch) -> [SystemChord: KeyAction] {
        var result: [SystemChord: KeyAction] = [:]
        let modifiers = [55, 58, 59, 56].map { PhysicalKey(code: $0) }
        for choice in 1..<16 where choice & 0b0101 != 0 {
            var pressed = Keyboard(plan), flags: KeyFlags = []
            pressed.switches = switches
            for (bit, key) in modifiers.enumerated() where choice & 1 << bit != 0 {
                flags.formUnion(key.modifier)
                _ = pressed.input(key, .down, source: 0, device: device, flags: flags, app: app)
            }
            for key in plan.actionKeys {
                var trial = pressed
                guard case .invoke(let action) = trial.input(key, .down, source: 0, device: device, flags: flags, app: app) else { continue }
                switch action {
                // These change the filter's own state, which sees no keys now.
                case .stream, .utility(.pasteFiles): continue
                default: result[SystemChord(key, flags)] = action
                }
            }
        }
        return result
    }
}
