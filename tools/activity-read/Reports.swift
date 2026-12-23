import Darwin
import Foundation
import HalcyonActivity

/// Only the query tool links this code. The suite never uploads, imports or
/// copies a crash body. A report timestamp isn't attributed to a live session.
package enum CrashReports {
    private static let names: [String: Product] = [
        "halcyon-wm": .wm, "Halcyon WM": .wm, "halcyon-bar": .bar, "Halcyon Bar": .bar,
        "halcyon-capture": .capture, "Halcyon Capture": .capture,
        "halcyon-media": .media, "Halcyon Media": .media,
        "halcyon-input": .input, "Halcyon Input": .input,
        "halcyon-settings": .settings, "Halcyon Settings": .settings,
        "halcyon-preview": .preview, "halcyon-shadow": .shadow, "halcyon-profile": .profile,
        "halcyon-activity": .activity
    ]

    private struct Header: Decodable {
        let name: String?
        let app_name: String?
        let timestamp: String
        let bug_type: String
    }

    private static func match(_ file: String) -> Product? {
        guard file.hasSuffix(".ips") else { return nil }
        for (name, app) in names where file.hasPrefix(name + "-") {
            let suffix = file.dropFirst(name.utf8.count + 1)
            if suffix.first?.isNumber == true { return app }
        }
        return nil
    }

    private static func metadata(_ file: URL) -> Header? {
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var s = stat()
        guard fstat(fd, &s) == 0, s.st_uid == getuid(), s.st_nlink == 1, s.st_mode & S_IFMT == S_IFREG else { return nil }
        // Read exactly one bounded line. Stack frames, diagnostics, paths and
        // the rest of the report are outside the activity reader's contract.
        var data = Data()
        var byte: UInt8 = 0
        while data.count < 4096, Darwin.read(fd, &byte, 1) == 1 {
            if byte == 10 { return try? JSONDecoder().decode(Header.self, from: data) }
            data.append(byte)
        }
        return nil
    }

    package static func rows(in folder: URL, since: Int64, through: Int64) throws -> [ActivityRow] {
        var info = stat()
        if lstat(folder.path, &info) != 0 && errno == ENOENT { return [] }
        guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(),
              let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]) else { throw ActivityFailure.storage }
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS Z"
        var result = [ActivityRow]()
        var count = 0
        for case let path as URL in files {
            guard let app = match(path.lastPathComponent) else { continue }
            count += 1
            guard count <= 256 else { throw ActivityFailure.query }
            guard let report = metadata(path), report.bug_type == "309",
                  let name = report.name ?? report.app_name, names[name] == app,
                  report.app_name.map({ names[$0] == app }) ?? true,
                  let date = clock.date(from: report.timestamp) ?? ISO8601DateFormatter().date(from: report.timestamp)
            else { continue }
            let time = Int64((date.timeIntervalSince1970 * 1_000).rounded())
            if (since...through).contains(time) {
                let item = ActivityItem(app, session: "", .crash, .report, .osReport, timeMS: time, uptimeNS: 0)
                result.append(ActivityRow(build: "", item: item))
            }
        }
        return result
    }
}
