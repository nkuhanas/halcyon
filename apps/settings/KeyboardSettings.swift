import DesktopProfile
import HalcyonActivity
import HalcyonEvents
import PointerPolicy
import SettingsUI

/// Live counters can change on every action. Don't parse the entire keyboard
/// map for a counter update or replace a draft when the owner changes themes.
@MainActor final class KeyboardSettings {
    private let snapshot: ProfileSnapshot
    private let model: KeyboardEditor
    private let status: EventFeed<Bool, KeyboardReport?>
    private let preferences: EventFeed<Bool, KeyboardPreferences?>

    init(_ model: KeyboardEditor, _ snapshot: ProfileSnapshot) {
        self.model = model
        self.snapshot = snapshot
        status = EventFeed(EventSignal(.keyStatus)) { _ in
            (true, PointerStore.installed.keyboardStatus())
        }
        preferences = EventFeed(EventSignal(.keyPreferences)) { _ in
            let selected = try ProfileSnapshot.current()
            guard selected.revision == snapshot.revision else { throw PointerFailure.conflict }
            return (true, try PointerStore.installed.keyboard(selected.profile.id,
                routes: Set(selected.profile.bindings.values)))
        }
    }

    func start() {
        model.save = { [weak self] in self?.apply($0) }
        status.start { [weak self] next in
            guard let self else { return }
            model.report = try? next.get()
        }
        preferences.start { [weak self] next in
            guard let self else { return }
            switch next {
            case .success(let image):
                model.receive(image)
            case .failure:
                model.conflict = true
                model.message = "Couldn’t read this profile. Refresh or reopen Settings."
            }
        }
    }

    func refresh() { status.refresh(); preferences.refresh() }

    func stop() { status.stop(); preferences.stop(); model.save = nil }

    private func apply(_ draft: KeyboardPreferences) {
        let revision = snapshot.revision
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    let current = try ProfileSnapshot.current()
                    guard current.revision == revision, current.profile.id == draft.profile,
                          Set(current.profile.bindings.values) == draft.routes else { throw PointerFailure.conflict }
                    return try PointerStore.installed.saveKeyboard(draft)
                }
            }.value
            switch result {
            case .success(let image):
                model.finish(image)
                if !EventSignal(.keyPreferences).publish() { model.message = "Saved. Input couldn’t be notified." }
                Activity.record(.info, .adjusted)
            case .failure:
                model.finish(nil)
                Activity.record(.warning, .controlFailed, .storage)
            }
        }
    }
}
