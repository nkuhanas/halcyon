import Foundation
import Scopes

/// An image pasted into another machine's tab. It travels among the keys of the connection already open, then is a file
/// there for a day, and its path is typed as a paste.
package enum Paste {
    package static let limit = 32 << 20

    package static func link(_ text: String) -> Bool { text.range(of: "^[0-9a-f]{8}$", options: .regularExpression) != nil }

    /// Starts with a byte that no UTF-8 key has.
    private static let start = Data([0xFF] + "image:".utf8), stop: UInt8 = 0xFE

    /// The key and the image, as text in between: SSH would act on "~." after a line end.
    package static func frame(key: Data, image: Data) -> Data {
        start + key.base64EncodedData() + Data(".".utf8) + image.base64EncodedData() + [stop]
    }

    /// Asks the other machine's relay whether the connection still works. It answers with `answer`.
    package static let ping = start + [stop]
    /// Terminals show nothing for this byte, and programs do not write it.
    package static let answer: UInt8 = 0

    /// Takes frames out of a terminal's input, however it is cut into pieces.
    package struct Reader: Sendable {
        package enum Step: Equatable, Sendable { case typed(Data), image(Data, key: Data), ping }
        private var frame: Data?
        package init() {}

        /// The next step, removed from `input`. Nil when more must come.
        package mutating func next(_ input: inout Data) -> Step? {
            while !input.isEmpty {
                guard var part = frame else {
                    let end = input.firstIndex(of: Paste.start[0]) ?? input.endIndex, typed = Data(input[..<end])
                    input = Data(input[end...])
                    if !typed.isEmpty { return .typed(typed) }
                    frame = Data()
                    continue
                }
                frame = nil
                let end = input.firstIndex(of: Paste.stop)
                // Past the limit, the rest is dropped.
                if part.count < Paste.limit * 3 / 2 { part += input[..<(end ?? input.endIndex)] }
                let head = min(part.count, Paste.start.count)
                guard part.prefix(head) == Paste.start.prefix(head) else {
                    // Not a frame. Only what was held is typed, and the rest is read again.
                    if let end { input = Data(input[end...]).dropFirst(); part.append(Paste.stop) } else { input = Data() }
                    return .typed(part)
                }
                guard let end else { (frame, input) = (part, Data()); return nil }
                input = Data(input[(end + 1)...])
                if part == Paste.start { return .ping }
                let fields = part.dropFirst(Paste.start.count).split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false)
                if fields.count == 2, let key = Data(base64Encoded: Data(fields[0])), let image = Data(base64Encoded: Data(fields[1])) {
                    return .image(image, key: key)
                }
            }
            return nil
        }
    }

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

    /// The path as a terminal pastes it. Anything but one plain path is refused.
    package static func typed(_ reply: String) -> Data? {
        let path = reply.trimmingCharacters(in: .newlines)
        guard path.range(of: "^/[A-Za-z0-9._/@+-]+[.]png$", options: .regularExpression) != nil else { return nil }
        return Data("\u{1B}[200~\(path)\u{1B}[201~".utf8)
    }
}
