import AppKit
import DesktopProfile
import UniformTypeIdentifiers

/// The folder association belongs to the OS. The reuse preference belongs
/// only to the active profile. Neither is an inferred permission to change
/// any file type, replace the file viewer or access an unregistered terminal.
package enum FileDefaults {
    package static var home: URL { FileManager.default.homeDirectoryForCurrentUser }
    package static var bundle: URL { DesktopTerminal.filesBundle(home: home) }
    package static var installed: Bool { DesktopTerminal.filesHost(home: home) != nil }

    package static func key(_ profile: String) -> String { "reuse." + profile }
    private static let domain = "io.halcyon.files"

    package static func reuse(_ profile: String) -> Bool {
        CFPreferencesAppSynchronize(domain as CFString)
        return (CFPreferencesCopyAppValue(key(profile) as CFString, domain as CFString) as? Bool) ?? true
    }

    package static func setReuse(_ value: Bool, profile: String) -> Bool {
        CFPreferencesSetAppValue(key(profile) as CFString, value as CFBoolean, domain as CFString)
        return CFPreferencesAppSynchronize(domain as CFString) && reuse(profile) == value
    }

    @MainActor
    package static func handler(_ type: UTType) -> URL? {
        NSWorkspace.shared.urlForApplication(toOpen: type)?.standardizedFileURL
    }

    @MainActor
    package static func handlesFolders(sample: URL) -> Bool {
        installed && handler(.folder) == bundle.standardizedFileURL
            && NSWorkspace.shared.urlForApplication(toOpen: sample)?.standardizedFileURL == bundle.standardizedFileURL
    }

    @MainActor
    package static func chooseFolders(useYazi: Bool) async throws {
        let app = useYazi ? bundle : URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app", isDirectory: true)
        guard !useYazi || installed else { throw Failure.unavailable }
        try await NSWorkspace.shared.setDefaultApplication(at: app, toOpen: UTType.folder)
        guard handler(.folder) == app.standardizedFileURL else { throw Failure.unconfirmed }
    }

    package enum Failure: Error { case unavailable, unconfirmed }

    package static func allowed(_ type: UTType) -> Bool {
        type.isDeclared && !type.isDynamic && type.conforms(to: .data) && type.preferredFilenameExtension != nil
            && ![UTType.executable, .application, .bundle, .directory, .package, .symbolicLink,
                 .aliasFile, .script, .url].contains { type.conforms(to: $0) }
            && ![UTType.item, .data, .content, .text, .image, .movie, .audio, .archive].contains(type)
    }

    @MainActor
    package static func candidates(_ type: UTType) -> [URL] {
        guard allowed(type) else { return [] }
        let apps = NSWorkspace.shared.urlsForApplications(toOpen: type)
        return Set(apps.map(\.standardizedFileURL)).filter { url in
            url.pathExtension == "app" && url != bundle && Bundle(url: url)?.executableURL != nil
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    @MainActor
    package static func choose(_ app: URL, for type: UTType) async throws {
        guard candidates(type).contains(app) else { throw Failure.unavailable }
        try await NSWorkspace.shared.setDefaultApplication(at: app, toOpen: type)
        guard handler(type) == app else { throw Failure.unconfirmed }
    }
}
