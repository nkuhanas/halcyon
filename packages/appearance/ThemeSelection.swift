import Foundation

/// One appearance preference per profile. A notification is an invalidation
/// hint only. A sender cannot specify a theme, a profile or an action.
@MainActor
package final class ThemeSelection: NSObject {
    private let signal: Notification.Name
    private let fallback: DesktopTheme
    private let read: () -> String?
    private let save: (String) -> Bool
    private var changed: ((DesktopTheme) -> Void)?
    package private(set) var current: DesktopTheme

    package convenience init(profile: String?, base: String?) {
        let key = if let profile, let base { DesktopTheme.preferenceKey(profile: profile, base: base) }
            else { DesktopTheme.preference }
        let domain = DesktopTheme.domain as CFString
        self.init(signal: .init(DesktopTheme.domain + ".changed"), fallback: .decode(base), read: {
            CFPreferencesAppSynchronize(domain)
            return CFPreferencesCopyAppValue(key as CFString, domain) as? String
        }, save: { value in
            CFPreferencesSetAppValue(key as CFString, value as CFString, domain)
            return CFPreferencesAppSynchronize(domain)
        })
    }

    // The qualification peer has a private store and notification name.
    package init(signal: Notification.Name, fallback: DesktopTheme,
                 read: @escaping () -> String?, save: @escaping (String) -> Bool) {
        self.signal = signal
        self.fallback = fallback
        self.read = read
        self.save = save
        self.current = read().flatMap(DesktopTheme.init(rawValue:)) ?? fallback
    }

    package func observe(_ update: @escaping (DesktopTheme) -> Void) {
        stop()
        changed = update
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(invalidated(_:)),
            name: signal, object: nil, suspensionBehavior: .coalesce)
        // Subscribe first. A change during launch cannot be missed.
        refresh()
    }

    package func stop() {
        DistributedNotificationCenter.default().removeObserver(self, name: signal, object: nil)
        changed = nil
    }

    @objc private func invalidated(_ notification: Notification) {
        if changed != nil { refresh() }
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
        DistributedNotificationCenter.default().postNotificationName(signal, object: nil,
                                                                       userInfo: nil, deliverImmediately: true)
        return current == theme
    }
}
