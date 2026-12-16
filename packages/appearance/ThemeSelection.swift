import Foundation
import HalcyonEvents

/// One appearance preference per profile. A notification is an invalidation
/// hint only. A sender cannot specify a theme, a profile or an action.
@MainActor
package final class ThemeSelection {
    private let signal: EventSignal
    private var token: EventToken?
    private let fallback: DesktopTheme
    private let read: () -> String?
    private let save: (String) -> Bool
    private var changed: ((DesktopTheme) -> Void)?
    package private(set) var current: DesktopTheme

    package convenience init(profile: String?, base: String?) {
        let key = if let profile, let base { DesktopTheme.preferenceKey(profile: profile, base: base) }
            else { DesktopTheme.preference }
        let domain = DesktopTheme.domain as CFString
        self.init(namespace: nil, fallback: .decode(base), read: {
            CFPreferencesAppSynchronize(domain)
            return CFPreferencesCopyAppValue(key as CFString, domain) as? String
        }, save: { value in
            CFPreferencesSetAppValue(key as CFString, value as CFString, domain)
            return CFPreferencesAppSynchronize(domain)
        })
    }

    // The qualification peer has a private store and notification name.
    package init(namespace: UUID?, fallback: DesktopTheme,
                 read: @escaping () -> String?, save: @escaping (String) -> Bool) {
        self.signal = EventSignal(.appearance, isolated: namespace)
        self.fallback = fallback
        self.read = read
        self.save = save
        self.current = read().flatMap(DesktopTheme.init(rawValue:)) ?? fallback
    }

    package func observe(_ update: @escaping (DesktopTheme) -> Void) {
        stop()
        changed = update
        token = signal.subscribe(on: .main) { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
        // Subscribe first. A change during launch cannot be missed.
        refresh()
    }

    package func stop() {
        token?.cancel()
        token = nil
        changed = nil
    }

    package func refresh() {
        let next = read().flatMap(DesktopTheme.init(rawValue:)) ?? fallback
        guard current != next else { return }
        current = next
        changed?(next)
    }

    @discardableResult
    package func choose(_ theme: DesktopTheme) -> Bool {
        refresh()
        guard theme != current else { return true }
        guard save(theme.rawValue) else { return false }
        refresh()
        signal.publish()
        return current == theme
    }
}
