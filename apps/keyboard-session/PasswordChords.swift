import Carbon
import KeyboardPolicy

/// While a password field is active, macOS hides key presses from the filter, so chords would type into the field.
/// Shortcuts registered with macOS still arrive then. Each is one exact chord: nothing typed is visible here.
@MainActor final class PasswordChords {
    private var handler: EventHandlerRef?
    private var registered: [UInt32: (key: EventHotKeyRef, action: KeyAction)] = [:]
    private var next: UInt32 = 0
    private static let signature: OSType = 0x4843_5057 // HCPW
    var action: ((KeyAction) -> Void)?
    var count: Int { registered.count }

    func set(_ chords: [SystemChord: KeyAction]) {
        for item in registered.values { UnregisterEventHotKey(item.key) }
        registered.removeAll()
        guard !chords.isEmpty, listen() else { return }
        for (chord, action) in chords {
            // Never reuse a number, so a late press of an old chord finds nothing.
            next &+= 1
            var key: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: next)
            if RegisterEventHotKey(UInt32(chord.key.code), Self.modifiers(chord.flags), id,
                                   GetEventDispatcherTarget(), 0, &key) == noErr, let key {
                registered[next] = (key, action)
            }
        }
    }

    private func listen() -> Bool {
        if handler != nil { return true }
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        return InstallEventHandler(GetEventDispatcherTarget(), { _, event, raw in
            var id = EventHotKeyID()
            guard let raw, GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                             nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  id.signature == PasswordChords.signature else { return OSStatus(eventNotHandledErr) }
            let number = id.id
            MainActor.assumeIsolated {
                let chords = Unmanaged<PasswordChords>.fromOpaque(raw).takeUnretainedValue()
                if let item = chords.registered[number] { chords.action?(item.action) }
            }
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler) == noErr
    }

    static func modifiers(_ flags: KeyFlags) -> UInt32 {
        var result = 0
        if flags.contains(.leftCommand) { result |= cmdKey }
        if flags.contains(.leftOption) { result |= optionKey }
        if flags.contains(.leftControl) { result |= controlKey }
        if flags.contains(.leftShift) { result |= shiftKey }
        return UInt32(result)
    }
}
