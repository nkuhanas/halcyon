import AppKit
import DesktopProfile
import UniformTypeIdentifiers

/// The folder association belongs to the OS. The reuse preference belongs
/// only to the active profile. The user's viewer preference is independent
/// of the Launch Services binding for ordinary folders.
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

    // NSFileViewer is a compatibility preference. Its value says nothing
    // about Finder-specific Apple events or Launch Services open requests.
    package enum Viewer: String {
        case system, halcyon, other

        package init(preference: Any?) {
            switch preference as? String {
            case DesktopTerminal.filesID: self = .halcyon
            case "com.apple.finder": self = .system
            case nil where preference == nil: self = .system
            default: self = .other
            }
        }
    }

    package static let viewerKey = "NSFileViewer"
    package static var viewer: Viewer {
        let domain = kCFPreferencesAnyApplication
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        else { return .other }
        return Viewer(preference: CFPreferencesCopyValue(viewerKey as CFString, domain,
            kCFPreferencesCurrentUser, kCFPreferencesAnyHost))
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
        guard handler(.folder) == app.standardizedFileURL,
              NSWorkspace.shared.urlForApplication(toOpen: home)?.standardizedFileURL == app.standardizedFileURL
        else { throw Failure.unconfirmed }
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
