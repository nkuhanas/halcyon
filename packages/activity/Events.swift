import Foundation

/// A controlled vocabulary at the write boundary, including failure paths.
/// Never persist an Error description, title, filename, argument or arbitrary message.
// observer is retired. It stays so older journal rows still decode.
package enum Product: String, Codable, CaseIterable, Sendable {
    case wm, bar, capture, preview, shadow, observer, profile, activity, input, settings, files, operations, media
}

package enum Severity: String, Codable, CaseIterable, Sendable {
    case info, warning, error, crash
}

package enum ActivityEvent: String, Codable, Sendable {
    case started, ready, stopped, failed, interrupted, retrying, recovered
    case holdCleared, requestHeld, launchWithheld, placementHeld, adjusted, restored, checkpoint, floatingOrder
    case workspaceFeed, displayGuard, controlFailed, topologyChanged, applicationStart, panelExit
    case accessNeeded, accessGranted, selectionCancelled, recordingStarted, recordingStopped
    case unverifiedAudio, imageSaved, videoSaved, gifSaved, exportFailed, interruptedFile, actionFailed
    case observerStarted, observerStopped, observationGap, observationPartial
    case dropped, report, windowReleased
    case jobStarted, jobEnded, escalationRaised, limitChanged
    case clippingStarted, clippingStopped
}

// Retired WM causes such as pauseFailed and fixture stay decodable for older journal rows.
package enum Cause: String, Codable, Sendable {
    case none, unknown, overflow, storage, integrity, runtime, unavailable, transport, unresponsive
    case process, channel, timeout, incompatible, busy, writerCrash, lease, cancelled, disabled, pauseFailed
    case unsafeSession, heldInput, secureEntry, remoteInput, sharedStream, lost, inventory, access, shortcut, topology, fixture
    case unverified, interruptedLayout, missingVisibility, controller, unsupported
    case writeTimeout, writeRefused, frameMismatch, streamMismatch, sizeMismatch, originMismatch, parkMismatch
    case reusedWindow, unsettledWindow, unconfirmedClose
    case landingLost, landingLaunchExpired, readback, changedFrame, focusChanged, noTarget, capacity, parking, refused
    case previousLaunch, destination, focus, expired, superseded, stream, closing
    case notReady, failed, recovery, stopped, stale, unconfirmed, repaired, missing, denied, changed
    case screenRecording, encoder, geometry, corrupt, audio, interrupted, clipboard, selection, limit, suspended
    case exited, signal, killed, interruptedSession, osReport
    case partial, gap, staleIdentity
}

package struct ActivityItem: Equatable, Codable, Sendable {
    package let app: Product
    package let session: String
    package let level: Severity
    package let event: ActivityEvent
    package let reason: Cause
    package var count: Int
    package let timeMS: Int64
    package let uptimeNS: UInt64

    package init(_ app: Product, session: String, _ level: Severity, _ event: ActivityEvent, _ reason: Cause = .none,
                 count: Int = 1, timeMS: Int64 = now, uptimeNS: UInt64 = DispatchTime.now().uptimeNanoseconds) {
        self.app = app
        self.session = session
        self.level = level
        self.event = event
        self.reason = reason
        self.count = count
        self.timeMS = timeMS
        self.uptimeNS = uptimeNS
    }

    package static var now: Int64 { Int64(Date().timeIntervalSince1970 * 1_000) }
    package static var sessionID: String { String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(12)) }

    package static func validID(_ value: String) -> Bool {
        value.utf8.count == 12 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    func valid() -> Bool {
        Self.validID(session) && timeMS > 0 && (1...Int(Int32.max)).contains(count) && event != .report
    }
}

/// The store validates this envelope again when reading. Foreign values can
/// never smuggle free text or control characters into terminal output.
package struct ActivityRow: Codable, Equatable, Sendable {
    package let build: String
    package let item: ActivityItem

    package init(build: String, item: ActivityItem) {
        self.build = build
        self.item = item
    }
}

package enum ActivityFailure: Error { case storage, integrity, query, version }
