import Darwin
import Foundation

package enum TerminalHistory {
    package struct Entry: Equatable, Sendable {
        package let command: String
        package let directory: String
        package init(command: String, directory: String) {
            self.command = command
            self.directory = directory
        }
    }

    package static func candidates(home: URL) -> [URL] {
        [URL(fileURLWithPath: "/opt/homebrew/bin/atuin"), URL(fileURLWithPath: "/usr/local/bin/atuin"),
         home.appendingPathComponent(".atuin/bin/atuin"), home.appendingPathComponent(".cargo/bin/atuin")]
    }

    /// The first candidate that resolves to a regular executable file. Homebrew links into its cellar.
    package static func executable(_ candidates: [URL]) -> URL? {
        candidates.first { url in
            var info = stat()
            return stat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG && access(url.path, X_OK) == 0
        }
    }

    package static func executable(home: URL) -> URL? { executable(candidates(home: home)) }

    /// atuin prints the newest 2000 matches oldest first.
    package static let arguments = ["search", "--limit", "2000", "--format", "{directory}\t{command}", "--print0", ""]

    /// Newest first, one row per command.
    package static func parse(_ data: Data) -> [Entry] {
        var seen = Set<String>()
        var result: [Entry] = []
        for record in data.split(separator: 0).reversed() where result.count < 2000 {
            guard let text = String(data: Data(record), encoding: .utf8), let tab = text.firstIndex(of: "\t") else { continue }
            let command = String(text[text.index(after: tab)...])
            guard !command.isEmpty, seen.insert(command).inserted else { continue }
            result.append(Entry(command: command, directory: String(text[..<tab])))
        }
        return result
    }
}

package struct AppEntry: Equatable, Sendable {
    package let name: String
    package let bundleID: String
    package let url: URL
    package init(name: String, bundleID: String, url: URL) {
        self.name = name
        self.bundleID = bundleID
        self.url = url
    }
}

package enum AppCatalog {
    package static func directories(home: URL) -> [URL] {
        ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) } + [home.appendingPathComponent("Applications", isDirectory: true)]
    }

    /// One entry per bundle ID, from the first directory that has it.
    package static func scan(_ directories: [URL]) -> [AppEntry] {
        var seen = Set<String>()
        var apps: [AppEntry] = []
        for directory in directories {
            let items = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                                       options: [.skipsHiddenFiles])) ?? []
            for url in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where url.pathExtension == "app" {
                let plist = url.resolvingSymlinksInPath().appendingPathComponent("Contents/Info.plist")
                guard let data = try? Data(contentsOf: plist),
                      let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                      let id = info["CFBundleIdentifier"] as? String, !id.isEmpty, seen.insert(id).inserted else { continue }
                let names = [info["CFBundleDisplayName"], info["CFBundleName"]].compactMap { $0 as? String }.filter { !$0.isEmpty }
                apps.append(AppEntry(name: names.first ?? url.deletingPathExtension().lastPathComponent, bundleID: id, url: url))
            }
        }
        return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
