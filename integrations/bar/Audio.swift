import AudioToolbox
import CoreAudio
import NativeBar

package enum Audio {
    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private static let master = AudioObjectPropertyElement(kAudioObjectPropertyElementMain)
    private static let levelSelectors = [kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                         kAudioDevicePropertyVolumeScalar]

    package static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: selector == kAudioHardwarePropertyDefaultOutputDevice
                                   ? kAudioObjectPropertyScopeGlobal : kAudioDevicePropertyScopeOutput, mElement: master)
    }

    private static func property(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var key = address(selector)
        var bytes: UInt32 = 4, value: UInt32 = 0
        guard AudioObjectHasProperty(id, &key),
              AudioObjectGetPropertyData(id, &key, 0, nil, &bytes, &value) == noErr, bytes == 4 else { return nil }
        return value
    }

    private static func writable(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Bool {
        var key = address(selector)
        var allowed: DarwinBoolean = false
        return AudioObjectIsPropertySettable(id, &key, &allowed) == noErr && allowed.boolValue
    }

    private static func outputID() -> AudioObjectID? {
        guard let id = property(system, kAudioHardwarePropertyDefaultOutputDevice), id != kAudioObjectUnknown
        else { return nil }
        return id
    }

    private static func level(_ device: AudioObjectID) -> (AudioObjectPropertySelector, Int)? {
        for selector in levelSelectors {
            if let bits = property(device, selector), (0...1).contains(Float(bitPattern: bits)) {
                return (selector, Int((Double(Float(bitPattern: bits)) * 100).rounded()))
            }
        }
        return nil
    }

    package static func output() -> Output? {
        guard let id = outputID() else { return nil }
        let level = level(id)
        let mute = property(id, kAudioDevicePropertyMute).flatMap { $0 <= 1 ? $0 != 0 : nil }
        let canMute = mute != nil && writable(id, kAudioDevicePropertyMute)
        let canAdjust = level.map { writable(id, $0.0) } ?? false
        guard id == outputID() else { return nil }
        return Output(device: id, percent: level?.1, muted: mute, canMute: canMute, canAdjust: canAdjust)
    }

    package enum Edit: Sendable, Equatable { case toggle, steps(Int) }
    package enum Change: Sendable, Equatable { case mute(Bool), percent(Int) }

    package static func propose(_ edit: Edit, on id: UInt32, current: Output?) -> Change? {
        guard let current, id == current.device else { return nil }
        switch edit {
        case .toggle:
            guard current.canMute, let value = current.muted else { return nil }
            return .mute(!value)
        case .steps(let steps):
            guard current.canAdjust, let value = current.percent, (0...100).contains(value),
                  (-50...50).contains(steps), steps != 0 else { return nil }
            return .percent(min(100, max(0, value + steps * 2)))
        }
    }

    // Only the trusted, local rail's committed pointer event calls this
    // method. Never send an adjustment to a replacement output.
    package static func change(_ edit: Edit, on device: UInt32) -> Bool {
        guard let change = propose(edit, on: device, current: output()) else { return false }
        let selector: AudioObjectPropertySelector
        var bits: UInt32
        switch change {
        case .mute(let flag):
            selector = kAudioDevicePropertyMute
            bits = flag ? 1 : 0
        case .percent(let percent):
            guard let value = level(device) else { return false }
            selector = value.0
            bits = (Float(percent) / 100).bitPattern
        }
        var key = address(selector)
        guard writable(device, selector), device == outputID(),
              AudioObjectSetPropertyData(device, &key, 0, nil, 4, &bits) == noErr,
              let seen = output(), seen.device == device else { return false }
        switch change {
        case .mute(let mute): return seen.muted == mute
        case .percent(let percent): return seen.percent.map { abs($0 - percent) <= 1 } ?? false
        }
    }
}
