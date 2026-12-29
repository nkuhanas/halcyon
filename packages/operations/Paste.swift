import Foundation
import Scopes

/// An image pasted into another machine's tab: a file there for a day, and its path typed as a paste.
package enum Paste {
    package static let limit = 32 << 20

    package static func link(_ text: String) -> Bool { text.range(of: "^[0-9a-f]{8}$", options: .regularExpression) != nil }

    package static func keep(_ image: Data, in folder: URL, now: Date) throws -> URL {
        guard image.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else { throw ScopeError("not a PNG image") }
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for old in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) {
            guard let changed = try? old.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  now.timeIntervalSince(changed) > 86_400 else { continue }
            try? files.removeItem(at: old)
        }
        let file = folder.appending(path: "image-\(UUID().uuidString.prefix(8).lowercased()).png")
        guard files.createFile(atPath: file.path, contents: image, attributes: [.posixPermissions: 0o600]) else {
            throw ScopeError("cannot write \(file.path)")
        }
        return file
    }

    /// The path as a terminal pastes it. The other machine said it, so anything but one plain path is refused.
    package static func typed(_ reply: String) -> Data? {
        let path = reply.trimmingCharacters(in: .newlines)
        guard path.range(of: "^/[A-Za-z0-9._/@+-]+[.]png$", options: .regularExpression) != nil else { return nil }
        return Data("\u{1B}[200~\(path)\u{1B}[201~".utf8)
    }
}
