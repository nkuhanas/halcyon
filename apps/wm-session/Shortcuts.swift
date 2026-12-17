import Carbon
import DesktopProfile
import OwnerDesktop

package struct Shortcut: Sendable {
    package let id: Int
    package let name: String
    package let command: Command
    let code, modifiers: UInt32

    package static func compile(_ profile: DesktopProfile) throws -> [Self] {
        let keys = [kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        let modifiers = [controlKey, optionKey, cmdKey, shiftKey]
        let slots = Set(profile.banks.joined())
        return try DesktopProfile.Transport.names.enumerated().compactMap { n, name in
            guard let route = profile.bindings[name] else { return nil }
            guard let command = Command.named(route, slots: slots) else { throw DesktopProfile.Issue.action }
            let group = DesktopProfile.Transport.groups[n / 8]
            return Self(id: n, name: name, command: command, code: UInt32(keys[n % 8]),
                        modifiers: group.reduce(0) { $0 | UInt32(modifiers[$1]) })
        }
    }

    static let installed = ProfileSnapshot.installed.flatMap { try? compile($0.profile) } ?? []
    static let commands = Dictionary(uniqueKeysWithValues: installed.map { (UInt32($0.id), $0.command) })
}

// EventHotKey registration is confined to the explicitly released interval.
// No keyboard monitor. A partial set is unusable and is torn down immediately.
@MainActor
final class Shortcuts {
    nonisolated private static let signature: OSType = 0x484c574d
    private static weak var active: Shortcuts?
    private var handler: EventHandlerRef?
    private var refs: [EventHotKeyRef] = []
    private var keyboard: KeyboardServer?
    private let route: (Command) -> Bool

    init(_ route: @escaping (Command) -> Bool) { self.route = route }

    func install(until: UInt64, resident: Bool) throws -> Int {
        guard Self.active == nil, refs.isEmpty, Clock.now < until,
              let target = GetApplicationEventTarget(), !Shortcut.installed.isEmpty else { throw TrialError.shortcut }
        if resident, let profile = ProfileSnapshot.installed {
            keyboard = try KeyboardServer(profile, connected: { [weak self] in self?.releaseTransport() }, offer: route)
            if profile.keyboardEnrolled { return Shortcut.installed.count }
        }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(target, { _, event, _ in
            var key = EventHotKeyID()
            guard let event, GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                               EventParamType(typeEventHotKeyID), nil,
                                               MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
                  key.signature == Shortcuts.signature, let command = Shortcut.commands[key.id]
            else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated { _ = Shortcuts.active?.route(command) }
            return noErr
        }, 1, &type, nil, &handler)
        guard status == noErr else { throw TrialError.shortcut }
        for shortcut in Shortcut.installed {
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
        keyboard?.stop()
        keyboard = nil
        releaseTransport()
    }

    private func releaseTransport() {
        if Self.active === self { Self.active = nil }
        for ref in refs { UnregisterEventHotKey(ref) }
        refs.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }
}
