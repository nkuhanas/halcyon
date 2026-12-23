import AppKit

@MainActor
package enum CaptureClipboard {
    /// Verify only what this operation wrote. Never inspect a previous item or
    /// overwrite a newer clipboard change to retry a failed write.
    package static func image(_ bytes: Data, to board: NSPasteboard) -> Bool {
        guard bytes.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else { return false }
        let revision = board.declareTypes([.png], owner: nil)
        guard board.changeCount == revision, board.setData(bytes, forType: .png),
              board.changeCount == revision else { return false }
        return board.data(forType: .png) == bytes && board.changeCount == revision
    }

    /// A file to paste as an attachment.
    package static func file(_ url: URL, to board: NSPasteboard) -> Bool {
        board.clearContents()
        let revision = board.changeCount
        return url.isFileURL && board.writeObjects([url as NSURL]) && board.changeCount == revision
    }

    package static func text(_ text: String, to board: NSPasteboard) -> Bool {
        guard !text.isEmpty else { return false }
        let revision = board.declareTypes([.string], owner: nil)
        guard board.changeCount == revision, board.setString(text, forType: .string),
              board.changeCount == revision else { return false }
        return board.string(forType: .string) == text && board.changeCount == revision
    }
}
