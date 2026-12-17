import AppKit
import DesktopCore
import HalcyonUI
import OwnerDesktop
import WindowPlanner

/// A launch hint for an unseen, profile-floated suite window. Freeze the
/// visible destination at the first cut. It must still be the same process
/// and on the same display at admission. Never recover a lost home this way.
package struct WorkspaceFloatOrigin {
    private let display: DisplayID
    private let birth: UInt64
    private let slot: Int

    private static func surface(_ bounds: Rect, on desk: OwnerDesk) -> DisplayID? {
        guard bounds.valid, !Screen.parked(bounds, on: desk.screens) else { return nil }
        let matches = desk.screens.filter { $0.work.intersection(bounds) * 2 > bounds.width * bounds.height }
        return matches.count == 1 ? matches[0].panel.id : nil
    }

    package init?(bounds: Rect, birth: UInt64, desk: OwnerDesk) {
        guard birth > 0, let display = Self.surface(bounds, on: desk),
              let home = desk.layout.visible[display], let slot = Slot.number(home) else { return nil }
        self.display = display
        self.birth = birth
        self.slot = slot
    }

    package func destination(_ bounds: Rect, birth: UInt64, desk: OwnerDesk) -> Int? {
        guard birth == self.birth, Self.surface(bounds, on: desk) == display,
              desk.layout.panel(for: Slot.id(slot))?.id == display else { return nil }
        return slot
    }
}

/// The WM owns membership and the tile/float decision. An opted-in app
/// carries out exactly that decision on its own NSWindow. A changed slot,
/// input generation or lifetime invalidates an outstanding retry.
package struct LayerReconciliation {
    package enum Step: Equatable { case settled, request, checkLater, held }
    private struct Pending {
        let layer: WorkspaceLayer
        let intent: UInt64
        let attempts: Int
        let due: UInt64
    }
    private var pending: [ManagedWindow: Pending] = [:]
    package init() {}

    package static func wantsFloat(_ id: ManagedWindow, in desk: OwnerDesk) -> Bool? {
        guard let home = desk.home(id), desk.layout.placed(id, in: home)?.visible == true,
              let tree = desk.layout.trees[home] else { return nil }
        return tree.isFloating(id.id)
    }

    package mutating func prune(_ present: (ManagedWindow) -> Bool) {
        if !pending.isEmpty { pending = pending.filter { present($0.key) } }
    }

    package mutating func step(_ id: ManagedWindow, expectedFloat: Bool, elevated: Bool,
                               intent: UInt64, now: UInt64) -> Step {
        guard expectedFloat != elevated else { pending[id] = nil; return .settled }
        let layer: WorkspaceLayer = expectedFloat ? .floating : .tiled
        var attempts = 0
        if let old = pending[id], old.layer == layer, old.intent == intent {
            if now < old.due { return .checkLater }
            guard old.attempts < 2 else { return .held }
            attempts = old.attempts
        }
        pending[id] = Pending(layer: layer, intent: intent, attempts: attempts + 1, due: now + 120 * Clock.ms)
        return .request
    }
}

extension Executor {
    /// Inspect the existing inventory. At most one app request for a changed
    /// layer per observation, no extra AX reads while its level is correct.
    func reconcileLayers(_ server: ServerCut, _ frames: NativeFrames, _ tx: Transactions, sequence: UInt64) {
        guard order.resident, !tx.uncertain, launching == nil, arrival == nil,
              sequence == intent, NSEvent.pressedMouseButtons == 0 else { return }
        layers.prune { frames.windows[$0] != nil }
        for (id, item) in frames.windows {
            guard item.bundle?.hasPrefix("io.halcyon.") == true, item.workspaceClient,
                  let row = server.rows[item.number], row.pid == item.life.pid, row.onScreen, row.manageable,
                  !Screen.parked(row.frame, on: tx.desk.screens),
                  let floating = LayerReconciliation.wantsFloat(id, in: tx.desk) else { continue }
            switch layers.step(id, expectedFloat: floating, elevated: row.workspaceFloat, intent: sequence, now: Clock.now) {
            case .settled, .held: continue
            case .checkLater: requestCut(Clock.now + 120 * Clock.ms)
            case .request:
                let epoch = activation
                do {
                    try item.requestLayer(floating ? .floating : .tiled, observed: row) {
                        try frames.grant.check(item)
                        guard sequence == self.intent, epoch == self.activation, ForegroundGuard.current == .local,
                              NSEvent.pressedMouseButtons == 0 else { throw WMFailure.stale }
                    }
                } catch {
                    // The next compositor read decides, even for an AX timeout.
                }
                requestCut(Clock.now + 24 * Clock.ms)
                return
            }
        }
    }
}
