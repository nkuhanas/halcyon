import CoreGraphics
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

package enum MediaChange: String, Sendable { case edited, trimmed }

/// One directory on the destination volume per attempt. No preferences, shared
/// temporary name, silent overwrite or scan for the most recent file.
package struct CaptureFiles: Sendable {
    package let staging: URL
    private let destination: URL
    private let stem: String
    package var movie: URL { staging.appendingPathComponent("clip.mp4") }
    var segments: URL { staging.appendingPathComponent("segments.mp4") }
    package var gif: URL { staging.appendingPathComponent("clip.gif") }
    package var image: URL { staging.appendingPathComponent("still.png") }

    package init(home: URL, kind: CaptureKind, at time: Date, clip: Bool = false) throws {
        let parent = home.appendingPathComponent(kind.records ? "Movies" : "Pictures", isDirectory: true)
        let folder = parent.appendingPathComponent(kind.records ? "Recordings" : "Screenshots", isDirectory: true)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = .current
        format.dateFormat = "yyyyMMdd_HHmmss"
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try self.init(in: folder, stem: (clip ? "clip-" : kind.records ? "recording-" : "screenshot-")
                                        + format.string(from: time))
    }

    /// A changed copy goes next to its original, which is never replaced.
    package init(beside original: URL, _ change: MediaChange) throws {
        let name = original.deletingPathExtension().lastPathComponent
        let suffix = "-" + change.rawValue
        try self.init(in: original.deletingLastPathComponent(), stem: name.hasSuffix(suffix) ? name : name + suffix)
    }

    private init(in destination: URL, stem: String) throws {
        self.destination = destination
        self.stem = stem
        var info = stat()
        guard lstat(destination.path, &info) == 0, info.st_uid == getuid(),
              info.st_mode & S_IFMT == S_IFDIR, info.st_mode & 0o022 == 0 else { throw CaptureIssue.storage }
        staging = destination.appendingPathComponent(".halcyon-" + UUID().uuidString, isDirectory: true)
        guard mkdir(staging.path, 0o700) == 0 else { throw CaptureIssue.storage }
    }

    package func cleanup() {
        for file in [movie, gif, image, segments] { _ = unlink(file.path) }
        _ = rmdir(staging.path)
    }

    package func publish(_ source: URL, unverified: Bool = false) throws -> URL {
        var info = stat()
        guard source == movie || source == image || source == gif,
              lstat(source.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_nlink == 1, info.st_uid == getuid(), info.st_size > 0,
              chmod(source.path, 0o600) == 0 else { throw CaptureIssue.storage }
        for i in 1...1000 {
            let name = stem + (unverified ? "-unverified" : "") + (i == 1 ? "" : "-\(i)") + "." + source.pathExtension
            let final = destination.appendingPathComponent(name)
            if renamex_np(source.path, final.path, UInt32(RENAME_EXCL)) == 0 { return final }
            guard errno == EEXIST else { throw CaptureIssue.storage }
        }
        throw CaptureIssue.storage
    }

    package func spaceAvailable() -> Bool {
        var fs = statfs()
        guard statfs(staging.path, &fs) == 0 else { return false }
        return UInt64(fs.f_bavail) * UInt64(fs.f_bsize) > 256 * 1024 * 1024
    }
}

package struct SavedCapture: Sendable {
    package let file: URL
    package let info: MediaInfo
    package let png: Data?
    package let thumbnail: CGImage?
    package let fallback: Bool

    package var markdown: String {
        let embed = info.format == "mp4" ? "" : "!"
        let title = info.format == "png" ? "Screenshot" : "Recording"
        return "\(embed)[\(title)](<\(file.absoluteString)>)"
    }

    @concurrent
    package static func save(_ image: CGImage, to files: CaptureFiles) async throws -> SavedCapture {
        defer { files.cleanup() }
        let bytes = try ImageCodec.png(image)
        try bytes.write(to: files.image, options: .withoutOverwriting)
        // Independently check the file on disk. Generating the thumbnail
        // performs the decode, so do not inflate the whole PNG a second time.
        let saved = try Data(contentsOf: files.image, options: .mappedIfSafe)
        guard saved == bytes, let source = CGImageSourceCreateWithData(saved as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              CGImageSourceGetStatus(source) == .statusComplete,
              let meta = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              meta[kCGImagePropertyPixelWidth] as? Int == image.width,
              meta[kCGImagePropertyPixelHeight] as? Int == image.height,
              let preview = ImageCodec.preview(source),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { throw CaptureIssue.corrupt }
        let info = MediaInfo(format: "png", width: image.width, height: image.height, seconds: 0, audio: false, images: 1)
        try Task.checkCancellation()
        return try SavedCapture(file: files.publish(files.image), info: info, png: bytes,
                                thumbnail: preview, fallback: false)
    }

    /// A movie this app already checked and published.
    package static func existing(_ file: URL) async throws -> SavedCapture {
        try await SavedCapture(file: file, info: MediaInfo.inspectVideo(file), png: nil,
                               thumbnail: ImageCodec.frame(file, seconds: 0, maximum: 180), fallback: false)
    }

    @concurrent
    package static func finish(_ files: CaptureFiles, kind: CaptureKind, planned: Pixels) async throws -> SavedCapture {
        let info = try await MediaInfo.inspectVideo(files.movie)
        guard info.width == planned.width, info.height == planned.height else { throw CaptureIssue.corrupt }
        if kind == .gif {
            // Never discard a playable original just because an export failed.
            do {
                try await AnimatedGIF.convert(files.movie, to: files.gif, info: info)
                let result = try MediaInfo.inspectImage(files.gif)
                guard result.format == "gif", result.width == info.width, result.height == info.height,
                      abs(result.seconds - info.seconds) < 0.10 else { throw CaptureIssue.corrupt }
                let preview = ImageCodec.preview(files.gif)
                return try SavedCapture(file: files.publish(files.gif), info: result, png: nil,
                                        thumbnail: preview, fallback: false)
            } catch {
                // The caller presents the fallback with its real type.
            }
        }
        let preview = try await ImageCodec.frame(files.movie, seconds: 0, maximum: 180)
        return try SavedCapture(file: files.publish(files.movie), info: info, png: nil,
                                thumbnail: preview, fallback: kind == .gif)
    }
}

package enum ImageCodec {
    package static func png(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard Pixels(image.width, image.height).valid,
              let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw CaptureIssue.encoder }
        CGImageDestinationAddImage(dest, image, [
            kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGCompressionFilter: IMAGEIO_PNG_FILTER_NONE]
        ] as CFDictionary)
        guard CGImageDestinationFinalize(dest), data.length > 0 else { throw CaptureIssue.encoder }
        return data as Data
    }

    package static func preview(_ url: URL) -> CGImage? {
        guard let input = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return preview(input)
    }

    static func preview(_ input: CGImageSource) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(input, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 180,
        ] as CFDictionary)
    }
}
