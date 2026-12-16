import AppKit
import DesktopCore
import OwnerDesktop
import Synchronization
import WindowPlanner

final class Fences: Sendable {
    let invalidations = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let cancelled = Atomic<Bool>(false)
    let revoked = Atomic<Bool>(false)
    let suspended = Atomic<Bool>(false)
    let inbox = OwnerInbox()
    let generation = Atomic<UInt64>(0)
    let pointer = Atomic<UInt64>(0)
    let landingLaunch = Mutex<LandingLaunch?>(nil)

    func cancel(hard: Bool) {
        if hard { revoked.store(true, ordering: .releasing) }
        cancelled.store(true, ordering: .releasing)
    }
}

final class Grant {
    let interlock: Interlock
    let peer: Lifetime
    let displays: DisplayCut
    let until: UInt64
    let fences: Fences
    let kind: TrialKind

    init(_ order: Commission, peer: Lifetime, interlock: Interlock,
         displays: DisplayCut, until: UInt64, fences: Fences) throws {
        self.interlock = interlock
        self.peer = peer
        self.displays = displays
        self.until = until
        self.fences = fences
        kind = order.kind
        guard order.resident, order.valid else { throw TrialError.lease }
        try check()
    }

    func check(_ target: NativeWindow? = nil) throws {
        if let target, !target.life.current { throw WMFailure.identityChanged }
        guard !fences.revoked.load(ordering: .acquiring),
              !fences.suspended.load(ordering: .acquiring) else { throw TrialError.lost }
        try IndependentStart.exclusive()
        guard Clock.now < until, peer.current, getppid() == peer.pid, !Wire.stopped,
              !fences.cancelled.load(ordering: .acquiring) else { throw TrialError.cancelled }
        if let issue = ForegroundGuard.current.refusal(during: kind) { throw issue }
        try interlock.ensure(.armed)
        try displays.validate()
    }
}

final class NativeFrames: FramePort {
    let grant: Grant
    var windows: [ManagedWindow: NativeWindow] = [:]
    var suspended: [UInt32: SuspendedWindow] = [:]
    private var signals: [Lifetime: WindowSignals] = [:]
    private var subscribed = Set<ManagedWindow>()
    private var suspect = Set<ManagedWindow>()
    private var sequence: UInt64 = 0

    init(_ grant: Grant) { self.grant = grant }

    func authorized() throws { try grant.check() }

    func admit(_ item: NativeWindow) throws {
        try grant.check(item)
        guard windows.count + suspended.count < OwnerDesk.limit, suspended[item.number] == nil,
              !windows.values.contains(where: { CFEqual($0.element, item.element) }),
              !suspended.values.contains(where: { CFEqual($0.handle.element, item.element) }),
              !windows.keys.contains(where: {
            $0.id == item.id.id || $0.alias == item.id.alias
        }) else { throw WMFailure.identityChanged }
        windows[item.id] = item
    }

    func hasStream(in slot: Int, desk: OwnerDesk) -> Bool {
        desk.layout.trees[Slot.id(slot)]?.members.contains { windows[$0]?.isStream == true } == true
    }

    // Install on the AX lane in small batches, after the first verified
    // layout. Unsupported notifications never prevent fallback discovery.
    func registerSignals() {
        guard grant.kind == .desktop, subscribed.count < windows.count else { return }
        let budget = Clock.now + 8 * Clock.ms
        for (id, item) in windows where !subscribed.contains(id) {
            guard Clock.now < budget, (try? grant.check(item)) != nil else { break }
            subscribed.insert(id)
            if signals[item.life] == nil {
                signals[item.life] = WindowSignals(item.life, sink: grant.fences.invalidations.continuation)
            }
            signals[item.life]?.watch(item)
        }
    }

    func retire(_ id: ManagedWindow) {
        if let old = windows.removeValue(forKey: id), !windows.values.contains(where: { $0.life == old.life }) {
            signals[old.life] = nil
        }
        subscribed.remove(id)
        suspect.remove(id)
    }

    func losses(_ cut: ServerCut, pending: Set<ManagedWindow>) -> [ManagedWindow: Departures.Evidence] {
        var changes: [ManagedWindow: Departures.Evidence] = [:]
        for (id, item) in windows {
            let status = item.departure(in: cut, suspect: suspect.contains(id) || pending.contains(id))
            changes[id] = status
            if status == nil { suspect.remove(id) }
        }
        return changes
    }

    func read(_ expected: Set<ManagedWindow>, confirming submitted: [ManagedWindow: PlacementRequest],
              checking: () throws -> Void) throws -> FrameSample {
        var mismatch: TrialError?
        do {
            return try FrameSettlement.read(submitted: !submitted.isEmpty, now: { Clock.now },
                                            wait: { usleep($0) }, check: { try self.authorized(); try checking() }) {
                mismatch = nil
                let server = try ServerCut()
                var frames: [ManagedWindow: Rect] = [:]
                for id in expected {
                    try checking()
                    guard let item = windows[id] else { throw WMFailure.missingWindow }
                    let frame: Rect
                    do { frame = try item.read(server) }
                    catch let error as WMFailure {
                        try checking()
                        // A different window can disappear between the
                        // census and an implicit focus update. Hand the
                        // loss back to reconciliation only before writes.
                        if submitted.isEmpty, grant.kind == .desktop,
                           let status = item.departure(in: server, suspect: true) {
                            guard status != .reused else { throw TrialError.reusedWindow }
                            suspect.insert(id)
                            throw WindowTransition()
                        }
                        throw error
                    }
                    try checking()
                    if let request = submitted[id], !request.verified(frame, screens: grant.displays.screens) {
                        mismatch = FrameSettlement.mismatch(request, actual: frame, stream: item.isStream)
                        throw WMFailure.noReadback
                    }
                    frames[id] = frame
                }
                sequence += 1
                return FrameSample(sequence: sequence, tick: Clock.now, frames: frames)
            }
        } catch WMFailure.noReadback {
            if let mismatch { throw mismatch }
            throw WMFailure.noReadback
        }
    }

    func submit(_ request: PlacementRequest, checking: () throws -> Void, beforeFirstWrite: () throws -> Void) throws {
        guard let target = windows[request.window] else {
            throw WMFailure.identityChanged
        }
        try grant.check(target)
        let current = try target.validateFrame(request.expected)
        var sent = false
        let screens = request.visible ? grant.displays.screens : []
        for step in FrameSettlement.steps(from: current, to: request.desired, stream: target.isStream,
                                          revealingOn: screens) {
            _ = try FrameSettlement.submit(request, step: step, screens: grant.displays.screens,
                                           now: { Clock.now }, wait: { usleep($0) }, check: {
                try grant.check(target)
                try checking()
            }, once: {
                try target.write(step, to: request.desired) {
                    try grant.check(target)
                    try checking()
                    if !sent {
                        try beforeFirstWrite()
                        sent = true
                    }
                }
            }, observe: { try target.read(ServerCut(single: target.number)) })
        }
    }
}
