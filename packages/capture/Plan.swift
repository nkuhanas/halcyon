import CoreGraphics
import Foundation

package enum CaptureKind: String, CaseIterable, Sendable {
    case full, still, video, gif
    package var records: Bool { self == .video || self == .gif }
    package var label: String {
        switch self {
        case .full: "Display"
        case .still: "Region"
        case .video: "MP4"
        case .gif: "GIF"
        }
    }
    package var limit: Int { self == .gif ? 60 : 4 * 3600 }
    package var fps: Int { self == .gif ? 15 : 30 }
}

package enum CaptureIssue: Error, Equatable {
    case geometry, changed, storage, corrupt, unsupported, busy, missing, encoder, cancelled, timeout
}

package struct Pixels: Sendable, Equatable {
    package let width, height: Int
    package init(_ width: Int, _ height: Int) {
        self.width = width
        self.height = height
    }
    package var description: String { "\(width) × \(height)" }
    package var valid: Bool {
        (1...16_384).contains(width) && (1...16_384).contains(height) && width * height <= 48_000_000
    }
}

/// Desktop frames and pointer locations are global AppKit points (bottom left).
/// The overlay and SCStream source rectangles are display-local, top left.
package struct Surface: Equatable, Sendable {
    package let id: UInt32
    package let frame: CGRect
    package let scale: CGFloat

    package init(id: UInt32, frame: CGRect, scale: CGFloat) {
        self.id = id
        self.frame = frame
        self.scale = scale
    }

    package static func under(_ point: CGPoint, in screens: [Surface]) throws -> Surface {
        let found = screens.filter { $0.frame.contains(point) }
        guard found.count == 1, let first = found.first else { throw CaptureIssue.changed }
        return first
    }

    package var bounds: CGRect { CGRect(origin: .zero, size: frame.size) }

    package func area(from a: CGPoint, to b: CGPoint) -> CGRect {
        // Clamp the drag to its starting screen. Never include the neighboring display.
        func clamp(_ value: CGFloat, _ maxValue: CGFloat) -> CGFloat {
            min(max(value.rounded(), 0), maxValue)
        }
        let x = clamp(a.x, bounds.width), y = clamp(a.y, bounds.height)
        return CGRect(x: x, y: y, width: clamp(b.x, bounds.width) - x,
                      height: clamp(b.y, bounds.height) - y).standardized
    }

    package func plan(_ kind: CaptureKind, _ rect: CGRect) throws -> FramePlan {
        guard id != 0, (1...4).contains(scale), !rect.isEmpty, rect == rect.integral,
              (1...16_384).contains(rect.width), (1...16_384).contains(rect.height),
              bounds.contains(rect), kind != .full || rect == bounds else { throw CaptureIssue.geometry }
        let source = Pixels(Int((rect.width * scale).rounded()), Int((rect.height * scale).rounded()))
        guard source.valid else { throw CaptureIssue.geometry }
        if !kind.records { return FramePlan(rect: rect, output: source, content: source) }
        guard min(source.width, source.height) >= 16 else { throw CaptureIssue.geometry }
        // Only pad or scale the destination. Do not expand a private crop to align H.264.
        let wide = source.width >= source.height
        let maxSize = kind == .gif ? Pixels(800, 900) : (wide ? Pixels(4096, 2304) : Pixels(2304, 4096))
        let factor = min(1, Double(maxSize.width) / Double(source.width),
                         Double(maxSize.height) / Double(source.height))
        let w = Int((Double(source.width) * factor).rounded())
        let h = Int((Double(source.height) * factor).rounded())
        guard min(w, h) >= 16 else { throw CaptureIssue.geometry }
        return FramePlan(rect: rect, output: Pixels(w + w % 2, h + h % 2), content: Pixels(w, h))
    }
}

package struct FramePlan: Sendable, Equatable {
    package let rect: CGRect
    package let output, content: Pixels
}

/// Stream start and recorder startup are separate callbacks, in either order.
/// Only the file delegate can allow inspection of a completed recording.
package struct RecordingState: Sendable {
    package enum Event { case streamStarted, writerStarted, stop, fileClosed, failed }
    package enum Action: Equatable { case none, showTimer, stopStream, checkFile, abort }
    private var stream = false, writer = false, stopRequested = false, stopping = false
    package private(set) var terminal = false
    package init() {}
    package mutating func receive(_ event: Event) -> Action {
        guard !terminal else { return .none }
        let wasRunning = stream && writer
        switch event {
        case .streamStarted: stream = true
        case .writerStarted: writer = true
        case .stop: stopRequested = true
        case .fileClosed:
            terminal = true
            return .checkFile
        case .failed:
            terminal = true
            return .abort
        }
        if stopRequested && stream && !stopping {
            stopping = true
            return .stopStream
        }
        if !wasRunning && stream && writer && !stopRequested { return .showTimer }
        return .none
    }
}
