import AppKit
import Carbon
import Foundation
import SuiteModel
import SuiteLink

/// A selection is never written to an app file or to a log. Only a writer
/// which successfully published the URLs may create a short-lived ticket.
package struct FileTicket: Sendable, Equatable {
    package let change: Int
    package let paths: [String]
    package let expires: UInt64
    package init(change: Int, paths: [String], now: UInt64) {
        self.change = change
        self.paths = paths
        expires = now + 120_000_000_000
    }

    package func valid(change: Int, at now: UInt64) -> Bool {
        self.change == change && now < expires
    }
}

package enum Board {
    static let marker = NSPasteboard.PasteboardType("io.halcyon.file-selection")

    /// Used by the signed copy client. No command line path list, shell
    /// expansion in Input, whitespace splitting or implicit newline stripping.
    package static func readPaths(_ fd: Int32) throws -> Data {
        let deadline = PacketIO.now + 2_000_000_000
        var bytes = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while bytes.count <= 49_152 {
            let now = PacketIO.now
            guard now < deadline else { throw LocalFailure.timeout }
            var item = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&item, 1, Int32((deadline - now + 999_999) / 1_000_000))
            if ready < 0 && errno == EINTR { continue }
            guard ready > 0 else { throw LocalFailure.timeout }
            let count = Darwin.read(fd, &chunk, chunk.count)
            if count < 0 && errno == EINTR { continue }
            guard count >= 0 else { throw LocalFailure.disconnected }
            if count == 0 { return bytes }
            bytes.append(contentsOf: chunk.prefix(count))
        }
        throw LocalFailure.protocolError
    }

    package static func paths(_ data: Data) -> [String]? {
        guard (2...49_152).contains(data.count), data.last == 0 else { return nil }
        let parts = data.dropLast().split(separator: 0, omittingEmptySubsequences: false)
        let values = parts.compactMap { String(data: $0, encoding: .utf8) }
        return values.count == parts.count && Clip.valid(values) ? values : nil
    }

    package static func safe(_ types: [NSPasteboard.PasteboardType]) -> Bool {
        !types.contains { ClipboardHistory.excluded.contains($0.rawValue) }
    }

    package static func read(_ board: NSPasteboard, change: Int) -> Clip? {
        guard board.changeCount == change, let types = board.types, safe(types),
              let items = board.pasteboardItems, (1...128).contains(items.count),
              items.allSatisfy({ safe($0.types) }) else { return nil }
        let result: Clip
        if types.contains(.fileURL) {
            var paths: [String] = []
            for item in items {
                guard let data = item.data(forType: .fileURL), data.count < 4096,
                      let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL,
                      url.host?.isEmpty != false, url.query == nil, url.fragment == nil else { return nil }
                paths.append(url.path)
            }
            guard Clip.valid(paths) else { return nil }
            result = .files(paths)
        } else {
            guard items.count == 1, types.contains(.string),
                  let data = items[0].data(forType: .string), data.count <= ClipboardHistory.maxEntry,
                  let text = String(data: data, encoding: .utf8), !text.isEmpty, !text.utf8.contains(0) else { return nil }
            result = .text(text)
        }
        return board.changeCount == change ? result : nil
    }

    /// Build all representations before replacing the pasteboard. Recalling
    /// history is local to this machine. A normal Yazi yank keeps native URLs.
    package static func publish(_ clip: Clip, to board: NSPasteboard, local: Bool) -> Int? {
        var items = [NSPasteboardItem]()
        switch clip {
        case .text(let value):
            guard !value.isEmpty, value.utf8.count <= ClipboardHistory.maxEntry else { return nil }
            let item = NSPasteboardItem()
            guard item.setString(value, forType: .string) else { return nil }
            items.append(item)
        case .files(let paths):
            guard Clip.valid(paths) else { return nil }
            for path in paths {
                let item = NSPasteboardItem()
                let url = URL(fileURLWithPath: path, isDirectory: false)
                guard item.setString(url.absoluteString, forType: .fileURL) else { return nil }
                items.append(item)
            }
            guard items[0].setString(paths.joined(separator: "\n"), forType: .string),
                  items[0].setString("1", forType: marker) else { return nil }
        }
        let declared = board.prepareForNewContents(with: local ? [.currentHostOnly] : [])
        guard board.writeObjects(items), declared == board.changeCount else { return nil }
        return declared
    }
}
