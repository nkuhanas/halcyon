import AppKit
import FileDefaults
import FilesLink
import DesktopProfile
import HalcyonActivity
import HalcyonAppearance
import HalcyonEvents
import HalcyonNotifications
import PointerPolicy
import SettingsUI

@MainActor
final class Session: NSObject {
    let model: Preferences
    private let appearance: ThemeSelection
    private let outline: OutlineSelection
    private let clip: ClipSelection
    private let revision: String
    private let files: FilesSettings
    private let keyboard: KeyboardSettings
    private let services: ServiceSettings
    private let operations: OperationsSettings

    private struct DeviceReading: Sendable {
        let input: PointerPreferences
        let status: PointerStatus?
    }

    private let readings: EventFeed<Bool, DeviceReading>
    private let journal = EventFeed<Bool, [ActivityNote]>(EventSignal(.activity)) { _ in
        let snapshot = try Journal.local.read(limit: 64)
        let clock = DateFormatter()
        clock.dateStyle = .none
        clock.timeStyle = .short
        let notes = snapshot.entries.reversed().map {
            let line = ActivityLine($0)
            let time = Date(timeIntervalSince1970: Double(line.item.timeMS) / 1000)
            return ActivityNote(id: line.id, app: line.product, title: line.title,
                                time: clock.string(from: time), issue: line.issue)
        }
        return (true, notes)
    }

    init(_ snapshot: ProfileSnapshot, checking: Bool) throws {
        let p = snapshot.profile
        let reading: DeviceReading
        let unavailable: Bool
        do {
            reading = try Self.read(snapshot)
            unavailable = false
        } catch {
            // Preserve access to the rest of Settings, but never save
            // defaults over an unreadable private preference file.
            if checking { throw error }
            reading = DeviceReading(input: try PointerPreferences(profile: p.id, rules: p.pointers ?? []), status: nil)
            unavailable = true
        }
        revision = snapshot.revision
        appearance = ThemeSelection(profile: p.id, base: p.theme)
        outline = OutlineSelection(profile: p.id)
        clip = ClipSelection(profile: p.id)
        model = Preferences(input: reading.input, theme: appearance.current, outlined: outline.current == .on,
                            banks: p.banks, focusFollowsPointer: p.focusFollowsPointer,
                            cursorFollowsWorkspace: p.cursorFollowsWorkspace == true)
        model.clip = clip.current
        services = ServiceSettings(model.services, revision: snapshot.revision)
        keyboard = KeyboardSettings(model.keyboard, snapshot)
        files = FilesSettings(model.files, profile: p.id, revision: snapshot.revision)
        operations = OperationsSettings(model.operations, home: FileManager.default.homeDirectoryForCurrentUser)
        model.status = reading.status
        if unavailable { model.unavailable(profileChanged: false) }
        model.selected = reading.status?.states.firstIndex(where: { $0 != .offline }) ?? 0
        readings = EventFeed(EventSignal(.pointerStatus)) { _ in
            let active = try ProfileSnapshot.current()
            guard active.revision == snapshot.revision else { throw PointerFailure.conflict }
            return (true, try Self.read(active))
        }
        super.init()
    }

    private nonisolated static func read(_ snapshot: ProfileSnapshot) throws -> DeviceReading {
        let p = snapshot.profile
        guard let defaults = p.pointers, !defaults.isEmpty else {
            return DeviceReading(input: try PointerPreferences(profile: p.id, rules: []), status: nil)
        }
        let store = PointerStore.installed
        let input = try store.read(p.id, defaults: defaults)
        let status = store.status().flatMap { state in
            state.profile == snapshot.revision || state.profile.isEmpty ? state : nil
        }
        return DeviceReading(input: input, status: status)
    }

    func start() {
        services.start()
        operations.start()
        files.start()
        appearance.observe { [weak self] in self?.model.theme = $0 }
        outline.observe { [weak self] in self?.model.outlined = $0 == .on }
        clip.observe { [weak self] in self?.model.clip = $0 }
        model.onChoose = { [weak self] in
            guard let self else { return }
            if appearance.choose($0) {
                model.appearanceMessage = nil
                FilesLink.refreshTheme()
            } else { model.appearanceMessage = "Couldn’t save this palette." }
        }
        model.onOutline = { [weak self] in
            guard let self else { return }
            model.appearanceMessage = outline.choose($0 ? .on : .off) ? nil : "Couldn’t save the outline setting."
        }
        model.onClip = { [weak self] in
            guard let self else { return }
            model.clipMessage = clip.choose($0) ? nil : "Couldn’t save the clip length."
        }
        model.onReload = { [weak self] in self?.refresh() }
        model.onRetry = { EventSignal(.pointerPreferences).publish() }
        model.onSave = { [weak self] in self?.save($0) }
        model.onAccess = {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }
        keyboard.start()
        readings.start { [weak self] next in
            guard let self, !model.saving else { return }
            switch next {
            case .success(let reading):
                model.status = reading.status
                if model.dirty && reading.input != model.saved {
                    model.conflict = true
                    model.message = "Another editor changed these settings."
                } else if !model.dirty && (reading.input != model.saved || model.conflict) {
                    model.replace(reading.input)
                }
            case .failure(let error):
                model.unavailable(profileChanged: (error as? PointerFailure) == .conflict)
            }
        }
        journal.start { [weak self] next in
            guard let self else { return }
            switch next {
            case .success(let notes): model.recent = notes; model.activityMessage = nil
            case .failure: model.recent = []; model.activityMessage = "The local activity log is unavailable."
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(stopped(_:)),
            name: NSWorkspace.didTerminateApplicationNotification, object: nil)
    }

    func visible(_ visible: Bool) {
        services.visibility(visible, page: model.section)
    }

    @objc private func stopped(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if app?.bundleIdentifier == "io.halcyon.bar" { services.disconnected(clipboard: false) }
        if app?.bundleIdentifier == "io.halcyon.input" {
            services.disconnected(clipboard: true)
            model.status = nil
            model.keyboard.report = nil
            readings.refresh()
        }
    }

    private func save(_ draft: PointerPreferences) {
        let expected = revision
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    let current = try ProfileSnapshot.current()
                    guard current.revision == expected, draft.profile == current.profile.id,
                          draft.defaults == current.profile.pointers else { throw PointerFailure.conflict }
                    return try PointerStore.installed.save(draft)
                }
            }.value
            switch result {
            case .success(let next):
                model.replace(next)
                model.message = EventSignal(.pointerPreferences).publish() ? "Saved" : "Saved. Input wasn’t notified."
                Activity.record(.info, .adjusted)
            case .failure(let error):
                model.saving = false
                model.conflict = (error as? PointerFailure) == .conflict
                model.message = model.conflict ? "Saved settings changed." : "Changes weren’t saved. Try again."
                Activity.record(.warning, .controlFailed, model.conflict ? .busy : .storage)
            }
            readings.refresh()
        }
    }

    func refresh() {
        appearance.refresh()
        outline.refresh()
        clip.refresh()
        if model.section == .files { files.refresh() }
        if model.section == .operations { operations.refresh() }
        services.refresh()
        keyboard.refresh()
        readings.refresh()
        journal.refresh()
    }

    func stop() {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        services.stop()
        keyboard.stop()
        readings.stop()
        journal.stop()
        appearance.stop()
        outline.stop()
        clip.stop()
    }
}
