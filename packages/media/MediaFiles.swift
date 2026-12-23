import Foundation

/// The files Media opens, by the extensions macOS can decode without help.
package enum MediaFiles {
    package static let pictures: Set = ["avif", "bmp", "gif", "heic", "heif", "ico", "icns", "jpe", "jpeg", "jpg", "jxl",
                                        "png", "psd", "tif", "tiff", "webp"]
    package static let playable: Set = ["aac", "aif", "aiff", "flac", "m4a", "m4v", "mov", "mp2", "mp3", "mp4", "mpeg",
                                        "mpg", "oga", "ogg", "opus", "ts", "wav"]

    /// Everything in the same folder that Media opens, in Finder's name order.
    @concurrent
    package static func folder(of file: URL) async -> [URL] {
        let folder = file.deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let open = names.filter { name in
            let kind = (name as NSString).pathExtension.lowercased()
            // A folder of .ts files is usually source code.
            return !name.hasPrefix(".") && kind != "ts" && (pictures.contains(kind) || playable.contains(kind))
        }
        // The open file keeps its place even if it has been moved or deleted since.
        return Set(open + [file.lastPathComponent]).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { folder.appendingPathComponent($0) }
    }

    /// The files beyond this one in either direction, nearest first.
    package static func beyond(_ file: URL, in list: [URL], forward: Bool) -> [URL] {
        guard let index = list.firstIndex(where: { $0.path == file.path }) else { return [] }
        return forward ? Array(list[(index + 1)...]) : list[..<index].reversed()
    }
}
