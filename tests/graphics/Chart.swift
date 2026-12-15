// Disposable feasibility fixture. Only its own SwiftUI pixels enter the Metal pipeline.
import AppKit
import CoreImage
import Metal
import SwiftUI

struct Chart: View {
    let revision: Int
    var body: some View {
        Canvas { context, size in
            let bg = Path(CGRect(origin: .zero, size: size))
            context.fill(bg, with: .color(.black))
            // Fixed reference bars occupy the left pane. Right pane tracks the editor.
            for i in 0..<16 {
                let magnitude = i < 8 ? 1 + (i * 3) % 7 : 1 + (i * 5 + revision * 3) % 7
                let bar = CGRect(x: i * 20 + 2, y: 144 - magnitude * 18, width: 16, height: magnitude * 18)
                context.fill(Path(bar), with: .color(i < 8 ? .green : .white))
            }
        }.frame(width: 320, height: 160)
    }
}

@MainActor final class Offscreen {
    let queue: any MTLCommandQueue
    let destination: any MTLTexture
    let context: CIContext
    var last: [UInt8]?
    var changed = 0
    var positiveGPUTimes = 0
    var durations: [UInt64] = []

    init?() {
        guard let gpu = MTLCreateSystemDefaultDevice(), let q = gpu.makeCommandQueue() else { return nil }
        queue = q
        let spec = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: 320, height: 160, mipmapped: false)
        spec.usage = [.shaderRead, .shaderWrite, .renderTarget]
        spec.storageMode = .shared
        guard let texture = gpu.makeTexture(descriptor: spec) else { return nil }
        destination = texture
        context = CIContext(mtlDevice: gpu, options: [.cacheIntermediates: false])
    }
    func check(_ view: Chart) -> Bool {
        let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        guard let frame = renderer.cgImage, frame.width == 320, frame.height == 160,
            let command = queue.makeCommandBuffer()
        else { return false }
        let inverted = CIImage(cgImage: frame).applyingFilter("CIColorInvert")
        context.render(
            inverted, to: destination, commandBuffer: command,
            bounds: inverted.extent, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { return false }
        if command.gpuEndTime > command.gpuStartTime { positiveGPUTimes += 1 }
        var pixels = [UInt8](repeating: 0, count: 320 * 160 * 4)
        pixels.withUnsafeMutableBytes { raw in
            destination.getBytes(
                raw.baseAddress!, bytesPerRow: 320 * 4,
                from: MTLRegionMake2D(0, 0, 320, 160), mipmapLevel: 0)
        }
        // Independently validate bar heights on the GPU output. White bars are now black.
        for i in 8..<16 {
            let black = (0..<160).filter { pixels[($0 * 320 + i * 20 + 8) * 4] < 4 }.count
            let expected = (1 + (i * 5 + view.revision * 3) % 7) * 18
            guard black == expected else { return false }
        }
        if let last {
            for y in 0..<160 {
                let x = y * 320 * 4
                guard pixels[x..<x + 640].elementsEqual(last[x..<x + 640]) else { return false }
            }
            guard pixels != last else { return false }
            changed += 1
            durations.append(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start)
        }
        last = pixels
        return true
    }
}
