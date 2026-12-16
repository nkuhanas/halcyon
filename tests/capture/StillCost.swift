import AppKit
import CaptureUI
import CaptureMedia
import OfflineMetrics

extension Checks {
    @MainActor
    static func benchmarkStill(in directory: URL, width: Int) async throws {
        guard directory.isFileURL, FileManager.default.fileExists(atPath: directory.path) else {
            throw Failure(label: "temporary root required")
        }
        let root = directory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let canvas = try Charts.image(Pixels(width, width * 9 / 16))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        var rows: [[UInt64]] = []
        for i in 0..<105 {
            let start = TaskSample.read()
            let files = try CaptureFiles(home: root, kind: .full, at: .now)
            let saved = try await SavedCapture.save(canvas, to: files)
            let published = TaskSample.read()
            guard let bytes = saved.png, CaptureClipboard.image(bytes, to: board) else { throw Failure(label: "PNG") }
            let end = TaskSample.read()
            if i >= 5 {
                rows.append([end.uptimeNs - start.uptimeNs, published.uptimeNs - start.uptimeNs,
                             end.cpuNs - start.cpuNs, end.energyNJ - start.energyNJ, end.maxPhysicalBytes,
                             end.residentBytes, UInt64(bytes.count)])
            }
            try FileManager.default.removeItem(at: saved.file)
        }
        print(String(decoding: try JSONEncoder().encode(rows), as: UTF8.self))
    }
}
