import OwnerDesktop

package enum TrialError: String, Error, Sendable, Codable {
    case process, channel, timeout, incompatible, busy, writerCrash, lease, cancelled, disabled, pauseFailed
    case unsafeSession, remoteInput, lost, inventory, access, shortcut, topology, fixture
    case unverified, interruptedLayout, controller, unsupported
    case writeTimeout, writeRefused, frameMismatch, streamMismatch, sizeMismatch, originMismatch, parkMismatch
    case reusedWindow, unsettledWindow, unconfirmedClose
    case landingLost, landingLaunchExpired, readback, changedFrame, focusChanged, noTarget, capacity, parking, refused

    package static func failure(_ reason: WMFailure) -> TrialError {
        switch reason {
        case .identityChanged, .ambiguous, .stale, .incomplete, .missingWindow: .inventory
        case .display: .topology
        case .noCorner: .parking
        case .noReadback: .readback
        case .drift: .changedFrame
        case .focusChanged: .focusChanged
        case .noTarget: .noTarget
        case .unsupported: .unsupported
        case .capacity: .capacity
        case .revoked, .leaseLost: .lost
        case .refused: .refused
        }
    }
}
