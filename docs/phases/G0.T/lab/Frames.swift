// Synthetic capture costs. No ScreenCaptureKit request or access to user pixels.
import CoreImage
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers

final class Canvas {
    let w: Int, h: Int, space = CGColorSpace(name: CGColorSpace.sRGB)!
    let device: MTLDevice, queue: MTLCommandQueue, texture: MTLTexture, context: CIContext
    let scene: CIImage
    var bytes: Data
    let area: CGRect
    var pngSize = 0

    init(_ width: Int, _ height: Int) {
        w = width
        h = height
        guard let gpu = MTLCreateSystemDefaultDevice(), let q = gpu.makeCommandQueue() else { exit(66) }
        device = gpu
        queue = q
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        desc.usage = [.shaderRead, .shaderWrite, .renderTarget]
        desc.storageMode = .shared
        texture = gpu.makeTexture(descriptor: desc)!
        context = CIContext(mtlDevice: gpu, options: [.cacheIntermediates: false])
        area = CGRect(x: 0, y: 0, width: w, height: h)
        var backing = Data(count: w * h * 4)
        backing.withUnsafeMutableBytes { raw in
            let p = raw.bindMemory(to: UInt32.self)
            for i in 0..<p.count {
                let x = (i % width) / 12
                let y = (i / width) / 12
                let color = UInt32(truncatingIfNeeded: x * 159733 + y * 982451)
                p[i] = 0xff00_0000 | color
            }
        }
        scene = CIImage(
            bitmapData: backing, bytesPerRow: w * 4, size: area.size, format: .BGRA8, colorSpace: space)
        bytes = Data(count: w * h * 4)
    }
    func draw(_ on: Bool) -> Bool {
        let bar = CIImage(color: on ? CIColor.green : CIColor.red).cropped(
            to: CGRect(x: 0, y: 0, width: 32, height: h))
        let image = bar.composited(over: scene)
        guard let command = queue.makeCommandBuffer() else { return false }
        context.render(image, to: texture, commandBuffer: command, bounds: area, colorSpace: space)
        command.commit()
        command.waitUntilCompleted()
        return command.status == .completed
    }
    func transfer(_ on: Bool) -> Bool {
        bytes.withUnsafeMutableBytes { raw in
            texture.getBytes(
                raw.baseAddress!, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            let p = raw.bindMemory(to: UInt8.self)
            return p[3] == 255 && (on ? p[1] > 250 && p[2] < 5 : p[2] > 250 && p[1] < 5)
        }
    }
    func encode(_ verify: Bool) -> Bool {
        let flags = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let source = CGDataProvider(data: bytes as CFData),
            let cg = CGImage(
                width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                space: space, bitmapInfo: CGBitmapInfo(rawValue: flags), provider: source, decode: nil,
                shouldInterpolate: false, intent: .defaultIntent),
            let dst = CFDataCreateMutable(nil, 0),
            let file = CGImageDestinationCreateWithData(dst, UTType.png.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(file, cg, nil)
        guard CGImageDestinationFinalize(file) else { return false }
        pngSize = CFDataGetLength(dst)
        if !verify { return pngSize > 1024 }
        guard let reader = CGImageSourceCreateWithData(dst, nil),
            let image = CGImageSourceCreateImageAtIndex(reader, 0, nil),
            image.width == w, image.height == h,
            let cgctx = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: space, bitmapInfo: flags)
        else { return false }
        cgctx.interpolationQuality = .none
        cgctx.draw(image, in: area)
        return bytes.withUnsafeBytes { memcmp($0.baseAddress!, cgctx.data!, $0.count) == 0 }
    }
}

#if CAPTURE
    @main struct FrameTrial {
        static func main() {
            let t = Int(CommandLine.arguments[1])!
            let w = [1280, 1920, 3840][t]
            let canvas = Canvas(w, w * 9 / 16)
            measure("gpuRender", 120) { i in canvas.draw(i % 2 == 0) }
            // Last index 124 is green. Measure the readback independently.
            measure("readback", 120) { _ in canvas.transfer(true) }
            measure("png", 16, 2) { _ in canvas.encode(false) }
            guard canvas.encode(true) else { exit(67) }
            print("{\"pngBytes\":\(canvas.pngSize),\"width\":\(canvas.w),\"height\":\(canvas.h)}")
        }
    }
#endif
