import DesktopCore
import Foundation

// All three peers are injected. No transport here can locate a program,
// connect to a user session or grant itself credentials.
package enum WorkflowIssue: String, Error, Sendable {
    case malformed, expired, stale, unavailable, overflow, wrongReceiver, wrongTab
    case wrongParent, missingFile, waitingForLoad, noEffect, decoyChanged, selectionChanged
    case attentionChanged, clipboardChanged, notIssued, ambiguous, reused, uncorrelated
    case wrongTask, wrongServer, wrongPane, paneExited, lostEvidence
}

package enum WorkflowResult: Equatable, Sendable {
    case verified
    case refused(WorkflowIssue)
    case effectUnknown(WorkflowIssue)
}

// A bounded independent readback envelope. This is the fixture peer's
// recording format, not a claim that any external app emits these fields.
package struct Readback<Value: Codable & Sendable>: Codable, Sendable {
    package let stamp: Stamp
    package let value: Value

    package init(_ stamp: Stamp, _ value: Value) {
        self.stamp = stamp
        self.value = value
    }

    package func encoded() throws(WorkflowIssue) -> [UInt8] {
        do {
            let bytes = try JSONEncoder().encode(self)
            guard bytes.count <= 65_536 else { throw WorkflowIssue.overflow }
            return Array(bytes)
        } catch let error as WorkflowIssue { throw error }
        catch { throw .malformed }
    }

    static func parse(_ packet: [UInt8], after previous: Stamp?) throws(WorkflowIssue) -> Self {
        guard packet.count <= 65_536 else { throw .overflow }
        guard !packet.isEmpty else { throw .lostEvidence }
        guard let cut = try? JSONDecoder().decode(Self.self, from: Data(packet)),
              cut.stamp.epoch > 0, cut.stamp.sequence > 0 else { throw .malformed }
        if let previous {
            guard cut.stamp.epoch == previous.epoch, cut.stamp.sequence > previous.sequence else { throw .stale }
        }
        return cut
    }
}
