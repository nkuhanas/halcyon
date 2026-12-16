import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// ImageIO keeps a multi-frame destination in memory until finalize. Use its
/// palette generation and LZW encoder for one opaque frame at a time. Only
/// accept the exact, full-canvas subset we produce here. No user GIF parsing.
package final class GIFStream {
    private let handle: FileHandle
    private let size: Pixels
    private var previous: CFData?
    private var previousStride = 0

    init(url: URL, size: Pixels) throws {
        self.size = size
        let descriptor = open(url.path, O_CREAT | O_WRONLY | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw CaptureIssue.storage }
        handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var header = Data("GIF89a".utf8)
        header.append(contentsOf: [UInt8(size.width & 255), UInt8(size.width >> 8),
                                   UInt8(size.height & 255), UInt8(size.height >> 8), 0x70, 0, 0])
        header.append(contentsOf: [0x21, 0xff, 0x0b])
        header.append(contentsOf: "NETSCAPE2.0".utf8)
        header.append(contentsOf: [3, 1, 0, 0, 0]) // loop indefinitely
        try handle.write(contentsOf: header)
    }

    func add(_ image: CGImage, ticks: Int) throws {
        guard (1...65535).contains(ticks), image.width == size.width, image.height == size.height else {
            throw CaptureIssue.encoder
        }
        let changed = difference(image)
        let cropped = changed.flatMap { image.cropping(to: $0) }
        let tile = cropped ?? image
        let encoded = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(encoded, UTType.gif.identifier as CFString, 1, nil)
        else { throw CaptureIssue.encoder }
        CGImageDestinationAddImage(dest, tile, nil)
        guard CGImageDestinationFinalize(dest) else { throw CaptureIssue.encoder }
        var block = try Self.imageBlock(encoded as Data, size: Pixels(tile.width, tile.height))
        if let changed, cropped != nil {
            let x = Int(changed.minX), y = Int(changed.minY)
            block[1] = UInt8(x & 255)
            block[2] = UInt8(x >> 8)
            block[3] = UInt8(y & 255)
            block[4] = UInt8(y >> 8)
        }
        // Disposal 1 retains earlier pixels outside the opaque tile.
        try handle.write(contentsOf: Data([0x21, 0xf9, 4, 4, UInt8(ticks & 255), UInt8(ticks >> 8), 0, 0]))
        try handle.write(contentsOf: block)
    }

    /// Desktop motion often affects only a caret or a small panel. Compare
    /// exact opaque BGRA bytes before palette reduction. No unchanged borders
    /// are re-encoded. An unfamiliar pixel layout simply emits a full frame.
    private func difference(_ frame: CGImage) -> CGRect? {
        let stride = frame.bytesPerRow
        guard frame.bitsPerPixel == 32, stride >= size.width * 4, stride <= 16_384,
              let data = frame.dataProvider?.data, CFDataGetLength(data) >= stride * size.height else {
            previous = nil
            return nil
        }
        defer { previous = data; previousStride = stride }
        guard let prior = previous, previousStride == stride else { return nil }
        return withExtendedLifetime((prior, data)) {
            guard let before = CFDataGetBytePtr(prior), let after = CFDataGetBytePtr(data) else { return nil }
            var x0 = size.width, y0 = size.height, x1 = 0, y1 = 0
            for y in 0..<size.height {
                let a = before + y * stride, b = after + y * stride
                if memcmp(a, b, size.width * 4) == 0 { continue }
                y0 = min(y0, y)
                y1 = y + 1
                var left = 0, right = size.width
                while left < x0 && memcmp(a + left * 4, b + left * 4, 4) == 0 { left += 1 }
                while right > x1 && memcmp(a + right * 4 - 4, b + right * 4 - 4, 4) == 0 { right -= 1 }
                x0 = left
                x1 = right
            }
            if y1 == 0 { return CGRect(x: 0, y: 0, width: 1, height: 1) }
            if x1 - x0 == size.width && y1 - y0 == size.height { return nil }
            return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        }
    }

    func finish() throws {
        try handle.write(contentsOf: Data([0x3b]))
        try handle.close()
    }

    /// Promote the image encoder's color table to a local table. Preserve the
    /// interlace flag and the original bounded chain of compressed sub-blocks.
    package static func imageBlock(_ data: Data, size: Pixels) throws -> Data {
        guard data.startIndex == 0, data.count > 24, data.count <= 4_194_304,
              data.starts(with: "GIF89a".utf8) || data.starts(with: "GIF87a".utf8)
        else { throw CaptureIssue.encoder }
        func word(_ i: Int) -> Int { Int(data[i]) | Int(data[i + 1]) << 8 }
        func tableSize(_ flags: UInt8) -> Int { flags & 128 == 0 ? 0 : (6 << Int(flags & 7)) }
        var offset = 13 + tableSize(data[10])
        func skipBlocks() throws {
            while offset < data.endIndex {
                let length = Int(data[offset])
                offset += 1 + length
                if length == 0 { return }
            }
            throw CaptureIssue.encoder
        }
        while offset < data.count, data[offset] == 0x21 {
            offset += 2
            try skipBlocks()
        }
        guard offset + 11 < data.count, data[offset] == 0x2c,
              word(offset + 1) == 0, word(offset + 3) == 0,
              word(offset + 5) == size.width, word(offset + 7) == size.height else { throw CaptureIssue.encoder }
        let flags = data[offset + 9]
        let local = flags & 128 != 0
        let colors = local ? flags : data[10]
        let table = local ? offset + 10 : 13
        let length = tableSize(colors)
        let start = offset + 10 + tableSize(flags)
        guard length > 0, start < data.count, (2...8).contains(data[start]) else { throw CaptureIssue.encoder }
        var bytes = Data(data[offset..<(offset + 9)])
        bytes.append(0x80 | (flags & 0x40) | (colors & 7))
        bytes.append(data[table..<(table + length)])
        offset = start + 1
        try skipBlocks()
        guard offset + 1 == data.count, data[offset] == 0x3b else { throw CaptureIssue.encoder }
        bytes.append(data[start..<offset])
        return bytes
    }
}
