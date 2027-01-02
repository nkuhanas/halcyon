import Foundation
import HalcyonEvents

package enum OutlineMode: String, Sendable {
    case on, off
    package static let standard: Self = .on
    package static func key(profile: String) -> String { "focusOutline." + profile }
}

/// How much a clip keeps, in seconds.
package enum ClipLength: String, CaseIterable, Sendable {
    case quarter = "15", half = "30", minute = "60", double = "120"
    package static let standard: Self = .half
    package var seconds: Int { Int(rawValue)! }
}

/// Whether clips include the microphone.
package enum ClipMic: String, Sendable {
    case on, off
    package static let standard: Self = .off
}

/// How loud the microphone is in clips, in percent. Above 100 makes a quiet one louder.
package struct ClipMicLevel: RawRepresentable, Equatable, Sendable {
    package static let maximum = 200
    package static let standard = Self(rawValue: "100")!
    package let percent: Int
    package var rawValue: String { String(percent) }

    package init?(rawValue: String) {
        guard let percent = Int(rawValue), (0...Self.maximum).contains(percent) else { return nil }
        self.percent = percent
    }
}

package typealias ClipMicSelection = AppearanceChoice<ClipMic>
package typealias ClipMicLevelSelection = AppearanceChoice<ClipMicLevel>
package typealias ClipSelection = AppearanceChoice<ClipLength>
package typealias OutlineSelection = AppearanceChoice<OutlineMode>
package typealias ThemeSelection = AppearanceChoice<DesktopTheme>

extension AppearanceChoice where Option == OutlineMode {
    package convenience init(profile: String) {
        self.init(key: OutlineMode.key(profile: profile), fallback: .standard)
    }
}

extension AppearanceChoice where Option == ClipLength {
    package convenience init(profile: String) {
        self.init(key: "clipLength." + profile, fallback: .standard)
    }
}

extension AppearanceChoice where Option == ClipMic {
    package convenience init(profile: String) {
        self.init(key: "clipMic." + profile, fallback: .standard)
    }
}

extension AppearanceChoice where Option == ClipMicLevel {
    package convenience init(profile: String) {
        self.init(key: "clipMicLevel." + profile, fallback: .standard)
    }
}

extension AppearanceChoice where Option == DesktopTheme {
    package convenience init(profile: String?, base: String?) {
        let key = if let profile, let base { DesktopTheme.preferenceKey(profile: profile, base: base) }
            else { DesktopTheme.preference }
        self.init(key: key, fallback: .decode(base))
    }
}

/// One appearance preference per profile. A notification is an invalidation
/// hint only. A sender cannot specify an option, a profile or an action.
@MainActor
package final class AppearanceChoice<Option: Equatable & Sendable & RawRepresentable> where Option.RawValue == String {
    private let signal: EventSignal
    private var token: EventToken?
    private let fallback: Option
    private let read: () -> String?
    private let save: (String) -> Bool
    private var changed: ((Option) -> Void)?
    package private(set) var current: Option

    private convenience init(key: String, fallback: Option) {
        let domain = DesktopTheme.domain as CFString
        self.init(namespace: nil, fallback: fallback, read: {
            CFPreferencesAppSynchronize(domain)
            return CFPreferencesCopyAppValue(key as CFString, domain) as? String
        }, save: { value in
            CFPreferencesSetAppValue(key as CFString, value as CFString, domain)
            return CFPreferencesAppSynchronize(domain)
        })
    }

    // The qualification peer has a private store and notification name.
    package init(namespace: UUID?, fallback: Option,
                 read: @escaping () -> String?, save: @escaping (String) -> Bool) {
        self.signal = EventSignal(.appearance, isolated: namespace)
        self.fallback = fallback
        self.read = read
        self.save = save
        self.current = read().flatMap { Option(rawValue: $0) } ?? fallback
    }

    package func observe(_ update: @escaping (Option) -> Void) {
        stop()
        changed = update
        token = signal.observe { [weak self] in self?.refresh() }
        // Subscribe first. A change during launch cannot be missed.
        refresh()
    }

    package func stop() {
        token?.cancel()
        token = nil
        changed = nil
    }

    package func refresh() {
        let next = read().flatMap { Option(rawValue: $0) } ?? fallback
        guard current != next else { return }
        current = next
        changed?(next)
    }

    @discardableResult
    package func choose(_ option: Option) -> Bool {
        refresh()
        guard option != current else { return true }
        guard save(option.rawValue) else { return false }
        refresh()
        signal.publish()
        return current == option
    }
}
