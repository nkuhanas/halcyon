#if os(macOS)
import AppKit
import Operations

/// The image on a clipboard, for another machine.
package enum CopiedImage {
    /// As PNG: one copied image file, or a copied picture. Nil when the clipboard also offers text, which pastes as before.
    package static func png(_ board: NSPasteboard) -> Data? {
        // Before the text: a copied file also offers its name or path as text.
        let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !files.isEmpty {
            guard files.count == 1, let found = try? files[0].resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  found.isRegularFile == true, let size = found.fileSize, size <= Paste.limit else { return nil }
            return (try? Data(contentsOf: files[0])).flatMap(encoded)
        }
        guard let types = board.types, !types.contains(.string) else { return nil }
        if types.contains(.png) { return board.data(forType: .png) }
        return types.contains(.tiff) ? board.data(forType: .tiff).flatMap(encoded) : nil
    }

    private static func encoded(_ data: Data) -> Data? {
        if data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) { return data }
        return NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
    }
}
#endif
