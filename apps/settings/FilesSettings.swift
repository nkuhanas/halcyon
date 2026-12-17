import AppKit
import DesktopProfile
import FileDefaults
import FilesLink
import SettingsUI
import UniformTypeIdentifiers

@MainActor
final class FilesSettings {
    private let model: FilePreferences
    private let profile, revision: String
    private var type: UTType?
    private var apps: [URL] = []

    init(_ model: FilePreferences, profile: String, revision: String) {
        self.model = model
        self.profile = profile
        self.revision = revision
    }

    func start() {
        model.send = { [weak self] action in self?.handle(action) }
    }

    func refresh() {
        guard !model.busy else { return }
        model.installed = FileDefaults.installed
        model.handlesFolders = FileDefaults.handlesFolders(sample: FileDefaults.home)
        model.folders = model.handlesFolders ? "Yazi via Halcyon Files"
            : Self.name(NSWorkspace.shared.urlForApplication(toOpen: FileDefaults.home))
        let viewer = FileDefaults.viewer
        model.revealsInYazi = viewer == .halcyon
        model.externalViewer = viewer == .other
        model.reuse = FileDefaults.reuse(profile)
        if let type { describe(type, keepingSelection: true) }
    }

    private static func name(_ url: URL?) -> String {
        url?.deletingPathExtension().lastPathComponent ?? "No default"
    }

    private func describe(_ value: UTType, keepingSelection: Bool) {
        let prior = model.selected.flatMap { apps.indices.contains($0) ? apps[$0] : nil }
        type = value
        let suffix = value.preferredFilenameExtension.map { "  ·  ." + $0 } ?? ""
        model.kind = (value.localizedDescription ?? value.identifier) + suffix
        apps = FileDefaults.candidates(value)
        let current = FileDefaults.handler(value)
        let names = apps.map(Self.name)
        model.candidates = zip(apps, names).enumerated().map { index, row in
            if names.filter({ $0 == row.1 }).count < 2 { return row.1 }
            let version = Bundle(url: row.0)?.infoDictionary?["CFBundleShortVersionString"] as? String
            return row.1 + " " + (version ?? "") + " · " + String(index + 1)
        }
        let index = current.flatMap { apps.firstIndex(of: $0) }
        model.current = index.map { model.candidates[$0] } ?? Self.name(current)
        model.selected = keepingSelection ? (prior.flatMap { apps.firstIndex(of: $0) } ?? index) : index
        if apps.isEmpty { model.changed("No installed app declares this type.", problem: true) }
    }

    // Only an explicit switch here may update this one global key. Refuse
    // a concurrent change or a third-party viewer we cannot restore.
    private func setViewer(_ enabled: Bool) throws {
        let current = FileDefaults.viewer
        guard enabled ? (current == .system && FileDefaults.installed) : current == .halcyon
        else { throw FileDefaults.Failure.unavailable }
        let key = FileDefaults.viewerKey as CFString
        let value: CFString? = enabled ? DesktopTerminal.filesID as CFString : nil
        CFPreferencesSetValue(key, value, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost),
              FileDefaults.viewer == (enabled ? .halcyon : .system) else { throw FileDefaults.Failure.unconfirmed }
    }

    private func handle(_ action: FilePreferences.Action) {
        guard !model.busy else { return }
        if case .refresh = action { refresh(); return }
        model.changed(nil)
        guard (try? ProfileSnapshot.current().revision) == revision else {
            model.changed("Profile changed. Reopen Settings.", problem: true)
            return
        }
        model.busy = true
        Task {
            defer { model.busy = false; refresh() }
            do {
                switch action {
                case .refresh: break
                case .folders(let enabled):
                    try await FileDefaults.chooseFolders(useYazi: enabled)
                    model.changed("Folder default updated.")
                case .viewer(let enabled):
                    try setViewer(enabled)
                    model.changed("Viewer preference saved. Some apps need to reopen.")
                case .browse:
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.allowsMultipleSelection = false
                    panel.prompt = "Open in Yazi"
                    guard await panel.begin() == .OK, let url = panel.url else { return }
                    try await FilesLink.show(url)
                case .reuse(let enabled):
                    guard FileDefaults.setReuse(enabled, profile: profile) else { throw FileDefaults.Failure.unconfirmed }
                    model.changed("Saved for this profile.")
                case .downloads:
                    let url = try FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask,
                                                          appropriateFor: nil, create: false)
                    try await FilesLink.show(url)
                case .finder:
                    let app = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app", isDirectory: true)
                    _ = try await NSWorkspace.shared.open([FileDefaults.home], withApplicationAt: app, configuration: .init())
                case .choose:
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = false
                    panel.canChooseFiles = true
                    panel.allowsMultipleSelection = false
                    panel.prompt = "Choose"
                    panel.message = "Choose an example to view its file type. The file stays closed."
                    guard await panel.begin() == .OK, let url = panel.url else { return }
                    guard let value = try url.resourceValues(forKeys: [.contentTypeKey]).contentType,
                          FileDefaults.allowed(value) else {
                        model.changed("Choose a document or media file with a specific type.", problem: true)
                        return
                    }
                    describe(value, keepingSelection: false)
                case .apply:
                    guard let type, let index = model.selected,
                          apps.indices.contains(index), model.candidates[index] != model.current else { return }
                    try await FileDefaults.choose(apps[index], for: type)
                    model.changed("Default app updated for this file type.")
                }
            } catch {
                switch action {
                case .folders: model.changed("macOS kept the folder app. You can still use Open Folder.", problem: true)
                case .finder, .downloads, .browse: model.changed("Couldn’t open the folder.", problem: true)
                default: model.changed("macOS didn’t confirm the change.", problem: true)
                }
            }
        }
    }
}
