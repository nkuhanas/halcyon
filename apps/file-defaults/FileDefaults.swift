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

    package enum Failure: Error { case unavailable, unconfirmed, invalid }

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

/// Which installed app opens each listed extension and URL scheme. Extensions,
/// never type identifiers: each check resolves the type the system declares now.
package struct HandlerPlan: Codable, Equatable, Sendable {
    package struct Entry: Codable, Equatable, Sendable {
        package let app: String
        package let extensions: [String]?
        package let schemes: [String]?
    }
    package let version: Int
    package let handlers: [Entry]

    package enum Target: Hashable, Sendable {
        case file(String), scheme(String)
        package var name: String {
            switch self { case .file(let name): "." + name; case .scheme(let name): name + ":" }
        }
    }

    /// Refused: a broad or executable type, such as a macro-enabled document, that Halcyon never assigns.
    package enum State: String, Sendable { case current, change, unavailable, refused }

    // Web and file schemes stay the owner's browser choice.
    private static let reserved: Set = ["http", "https", "file", "ftp", "about", "data", "blob", "javascript"]

    package var targets: [(app: String, target: Target)] {
        handlers.flatMap { entry in
            (entry.extensions ?? []).map { (entry.app, Target.file($0)) } + (entry.schemes ?? []).map { (entry.app, .scheme($0)) }
        }
    }

    package static func decode(_ data: Data) throws -> Self {
        guard (1...65_536).contains(data.count),
              let plan = try? JSONDecoder().decode(Self.self, from: data),
              let original = try? JSONSerialization.jsonObject(with: data) as? NSDictionary,
              let normalized = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(plan)) as? NSDictionary,
              original == normalized, plan.version == 1, (1...32).contains(plan.handlers.count),
              Set(plan.handlers.map(\.app)).count == plan.handlers.count,
              plan.handlers.allSatisfy({ entry in
                  (try? /[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+/.wholeMatch(in: entry.app)) != nil
                      && !((entry.extensions ?? []) + (entry.schemes ?? [])).isEmpty }) else { throw FileDefaults.Failure.invalid }
        let targets = plan.targets.map(\.target)
        guard targets.count <= 512, Set(targets).count == targets.count, targets.allSatisfy({ target in
            switch target {
            case .file(let name): (try? /[a-z0-9]{1,16}/.wholeMatch(in: name)) != nil
            case .scheme(let name): (try? /[a-z][a-z0-9+.-]{0,31}/.wholeMatch(in: name)) != nil && !reserved.contains(name)
            }
        }) else { throw FileDefaults.Failure.invalid }
        return plan
    }

    @MainActor
    private static func resolve(_ app: String, _ target: Target) -> (state: State, candidate: URL?) {
        func id(_ url: URL?) -> String? { url.flatMap { Bundle(url: $0)?.bundleIdentifier } }
        let handler: String?, candidate: URL?
        switch target {
        case .file(let name):
            guard let type = UTType(filenameExtension: name), type.isDeclared else { return (.unavailable, nil) }
            guard FileDefaults.allowed(type) else { return (.refused, nil) }
            (handler, candidate) = (id(FileDefaults.handler(type)), FileDefaults.candidates(type).first { id($0) == app })
        case .scheme(let name):
            guard let url = URL(string: name + ":") else { return (.unavailable, nil) }
            (handler, candidate) = (id(NSWorkspace.shared.urlForApplication(toOpen: url)),
                                    NSWorkspace.shared.urlsForApplications(toOpen: url).first { id($0) == app })
        }
        return (handler == app ? .current : candidate == nil ? .unavailable : .change, candidate)
    }

    @MainActor
    package func check() -> [(app: String, target: Target, state: State)] {
        targets.map { ($0.app, $0.target, Self.resolve($0.app, $0.target).state) }
    }

    /// Checks every target before changing any, then confirms the whole plan.
    @MainActor
    package func apply() async throws -> Int {
        let pending = targets.map { ($0, Self.resolve($0.app, $0.target)) }.filter { $0.1.state != .current }
        guard pending.allSatisfy({ $0.1.state == .change }) else { throw FileDefaults.Failure.unavailable }
        for ((_, target), found) in pending {
            guard let app = found.candidate else { continue }
            switch target {
            case .file(let name):
                guard let type = UTType(filenameExtension: name) else { throw FileDefaults.Failure.unavailable }
                try await NSWorkspace.shared.setDefaultApplication(at: app, toOpen: type)
            case .scheme(let name):
                try await NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: name)
            }
        }
        guard check().allSatisfy({ $0.state == .current }) else { throw FileDefaults.Failure.unconfirmed }
        return pending.count
    }
}
