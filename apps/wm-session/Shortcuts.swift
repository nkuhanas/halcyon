import Carbon
import OwnerDesktop

package struct Shortcut: Sendable {
    package let id: Int
    package let name: String
    package let command: Command
    let code, modifiers: UInt32

    package static let all: [Self] = {
        let keys = [kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        let modifiers = [("ctrl", controlKey), ("alt", optionKey), ("cmd", cmdKey), ("shift", shiftKey)]
        let groups = [[0, 1], [0, 1, 3], [0, 1, 2], [0, 1, 2, 3], [0, 2], [0, 2, 3], [1, 2], [1, 2, 3]]
        return (0..<64).compactMap { n in
            guard let route = Command.chord(n) else { return nil }
            let flags = groups[n / 8].map { modifiers[$0] }
            let transport = flags.map(\.0).joined(separator: "-") + "-f\(13 + n % 8)"
            return Shortcut(id: n, name: transport, command: route, code: UInt32(keys[n % 8]),
                            modifiers: flags.reduce(0) { $0 | UInt32($1.1) })
        }
    }()
}

// EventHotKey registration is confined to the explicitly released interval.
// No keyboard monitor. A partial set is unusable and is torn down immediately.
@MainActor
final class Shortcuts {
    nonisolated private static let signature: OSType = 0x484c574d
    private static weak var active: Shortcuts?
    private var handler: EventHandlerRef?
    private var refs: [EventHotKeyRef] = []
    private let route: (Command) -> Void

    init(_ route: @escaping (Command) -> Void) { self.route = route }

    func install(until: UInt64) throws -> Int {
        guard Self.active == nil, refs.isEmpty, Clock.now < until,
              let target = GetApplicationEventTarget(), Shortcut.all.count == 56 else { throw TrialError.shortcut }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(target, { _, event, _ in
            var key = EventHotKeyID()
            guard let event, GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                               EventParamType(typeEventHotKeyID), nil,
                                               MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
                  key.signature == Shortcuts.signature, let command = Command.chord(Int(key.id))
            else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated { Shortcuts.active?.route(command) }
            return noErr
        }, 1, &type, nil, &handler)
        guard status == noErr else { throw TrialError.shortcut }
        for shortcut in Shortcut.all {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: UInt32(shortcut.id))
            guard Clock.now < until, !Wire.stopped,
                  RegisterEventHotKey(shortcut.code, shortcut.modifiers, id, target, 0, &ref) == noErr,
                  let ref else {
                uninstall()
                throw TrialError.shortcut
            }
            refs.append(ref)
        }
        Self.active = self
        return refs.count
    }

    func uninstall() {
        if Self.active === self { Self.active = nil }
        for ref in refs { UnregisterEventHotKey(ref) }
        refs.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }
}
