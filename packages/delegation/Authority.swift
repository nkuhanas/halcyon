import DesktopCore

// The test issuer vouches for the entire context. Tokens are opaque values. A new
// broker cannot accept an old witness even if every numeric identifier repeats.
final class Witness: Sendable {}

package struct FixtureIdentity: Sendable {
    let issuer: Witness
    let serial: UInt64
    package let principal: PrincipalID
    package let login: SessionID
    package let project, task: String
    package let attempt: UInt64
    package let session: SessionID
}

package struct LeaseChannel: Sendable {
    let witness: Witness
    package let generation: UInt64
    package let expires: Tick
}

package struct AttentionTicket: Sendable {
    let issuer: Witness
    let generation: UInt64
}

package struct LeaseWindow: Hashable, Sendable {
    package let id: WindowID
    package let birth, pid: UInt64

    package init(id: WindowID, birth: UInt64, pid: UInt64 = 1) {
        self.id = id
        self.birth = birth
        self.pid = pid
    }
}

package struct LeaseScope: Equatable, Sendable {
    package let allocation: UInt64
    package let display: DisplayID
    package let workspace: SpaceID
    package let workspaceGeneration: UInt64
    package let windows: Set<LeaseWindow>

    package init(
        allocation: UInt64, display: DisplayID, workspace: SpaceID, workspaceGeneration: UInt64,
        windows: Set<LeaseWindow>
    ) {
        self.allocation = allocation
        self.display = display
        self.workspace = workspace
        self.workspaceGeneration = workspaceGeneration
        self.windows = windows
    }

    func valid(in login: SessionID) -> Bool {
        let name = workspace.rawValue
        guard allocation > 0, display.session == login, display.generation > 0, display.epoch > 0,
            workspaceGeneration > 0, (1...96).contains(name.utf8.count),
            !name.hasPrefix("owner."), !name.hasPrefix("internal."),
            (1...1024).contains(windows.count)
        else { return false }
        var ids = Set<WindowID>()
        var births: [UInt64: UInt64] = [:]
        for w in windows {
            guard w.id.session == login, w.id.epoch == display.epoch, w.id.generation > 0,
                w.birth > 0, w.pid > 0, ids.insert(w.id).inserted,
                births[w.pid, default: w.birth] == w.birth else { return false }
            births[w.pid] = w.birth
        }
        return true
    }
}

package enum LeaseAction: String, Sendable, CaseIterable {
    case layout, editModel, read, observe, widget, receipt, cancel
    case type, activate, focus, pointer, clipboard, capture

    package static let background: Set<Self> = [
        .layout, .editModel, .read, .observe, .widget, .receipt, .cancel,
    ]
}

package enum LeaseDenial: String, Sendable {
    case revoked, expired, disconnected, displayLost, suspended, identityChanged, policyChanged
    case denied, busy, staleRevision, wrongTarget, staleKey, intentConflict, quarantined, unavailable
    case cancelled, timedOut, readbackMissing, helperLost
    case attention = "No global input, focus, clipboard or capture grant"
}

package enum LeaseOffer: Equatable, Sendable {
    case admitted(UInt64)
    case duplicate(UInt64)
    case denied(LeaseDenial)
}

package enum LeaseStatus: String, Sendable {
    case queued, issued, verified, cancelled, effectUnknown
}

// Owner-only audit data. Credentials, raw payloads and global revisions never
// travel on the filtered receipt path.
package struct LeaseReceipt: Sendable {
    package let id, key, generation: UInt64
    package let identity: FixtureIdentity
    package let scope: LeaseScope
    package let targets: Set<LeaseWindow>
    package let action: LeaseAction
    package let revision: UInt64
    package let offeredAt, deadline: Tick
    package internal(set) var issuedAt, acknowledgedAt, finishedAt: Tick?
    package internal(set) var observedRevision: UInt64?
    package internal(set) var status: LeaseStatus = .queued
    package internal(set) var reason: LeaseDenial?
    // Retrieval only. Neither a complete transport write nor acknowledgment
    // by a remote client follows from reading this in-memory outcome.
    package internal(set) var retrieved = false
    let order: Int
    let witness: Witness
}

package struct ClientReceipt: Sendable, Equatable {
    package let key: UInt64
    package let action: LeaseAction
    package let status: LeaseStatus
    package let reason: LeaseDenial?
}

package struct LeaseTotals: Sendable {
    package internal(set) var offered = 0, admitted = 0, denied = 0, duplicate = 0
    package internal(set) var issued = 0, verified = 0, unknown = 0, cancelled = 0
    package var unresolved: Int { admitted - verified - unknown - cancelled }
}
