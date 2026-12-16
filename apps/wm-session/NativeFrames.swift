import AppKit
import DesktopCore
import OwnerDesktop
import Synchronization
import WindowPlanner

final class Fences: Sendable {
    let cancelled = Atomic<Bool>(false)
    let revoked = Atomic<Bool>(false)
    let intent = Atomic<UInt64>(0)
    let generation = Atomic<UInt64>(0)

    func cancel(hard: Bool) {
        if hard { revoked.store(true, ordering: .releasing) }
        cancelled.store(true, ordering: .releasing)
    }
}

final class Grant {
    let interlock: Interlock
    let peer: Lifetime
    let vendor: Incumbent
    let monitor: TrialChild
    let displays: DisplayCut
    let until: UInt64
    let fences: Fences
    let fixture: Lifetime?
    let kind: TrialKind

    init(_ order: Commission, peer: Lifetime, interlock: Interlock, vendor: Incumbent,
         displays: DisplayCut, until: UInt64, fences: Fences) throws {
        self.interlock = interlock
        self.peer = peer
        self.vendor = vendor
        self.displays = displays
        self.until = until
        self.fences = fences
        kind = order.kind
        if kind == .proof {
            guard let pid = order.fixture, let own = Bundle.main.executableURL?.resolvingSymlinksInPath() else {
                throw TrialError.fixture
            }
            let child = try Lifetime(pid)
            guard try child.executable() == own.deletingLastPathComponent()
                .appendingPathComponent("halcyon-wm-stage").path else { throw TrialError.fixture }
            fixture = child
        } else {
            guard order.fixture == nil else { throw TrialError.fixture }
            fixture = nil
        }
        monitor = try vendor.monitor(.disabled)
        try check()
    }

    func check(_ target: NativeWindow? = nil, cleaning: Bool = false) throws {
        guard !fences.revoked.load(ordering: .acquiring), vendor.lifetime.current, monitor.quiet else {
            throw TrialError.lost
        }
        if cleaning {
            guard Clock.now < until + 750 * Clock.ms else { throw TrialError.lost }
        } else {
            guard Clock.now < until, peer.current, getppid() == peer.pid, !Wire.stopped,
                  !fences.cancelled.load(ordering: .acquiring) else { throw TrialError.cancelled }
        }
        if let issue = ForegroundGuard.current.refusal(during: kind) { throw issue }
        if let target, let fixture, target.life != fixture { throw TrialError.fixture }
        try interlock.ensure(.armed, cleaning: cleaning)
        try displays.validate()
    }
}

final class NativeFrames: FramePort {
    let grant: Grant
    var windows: [ManagedWindow: NativeWindow] = [:]
    private var order: [ManagedWindow] = []
    private var sequence: UInt64 = 0
    private var submitted: [ManagedWindow: PlacementRequest] = [:]

    init(_ grant: Grant) { self.grant = grant }

    func authorized() throws { try grant.check() }

    func admit(_ item: NativeWindow) throws {
        try grant.check(item)
        guard windows.count < OwnerDesk.limit, !windows.keys.contains(where: {
            $0.id == item.id.id || $0.alias == item.id.alias
        }) else { throw WMFailure.identityChanged }
        windows[item.id] = item
    }

    func hasStream(in slot: Int, desk: OwnerDesk) -> Bool {
        desk.layout.trees[Slot.id(slot)]?.members.contains { windows[$0]?.isStream == true } == true
    }

    func retire(_ id: ManagedWindow) {
        windows[id] = nil
        order.removeAll { $0 == id }
    }

    func read(_ expected: Set<ManagedWindow>) throws -> FrameSample {
        let timeout = Clock.now + 180 * Clock.ms
        repeat {
            try authorized()
            do {
                let server = try ServerCut()
                var frames: [ManagedWindow: Rect] = [:]
                for id in expected {
                    guard let item = windows[id] else { throw WMFailure.missingWindow }
                    let frame = try item.read(server)
                    if let request = submitted[id], !request.verified(frame, screens: grant.displays.screens) {
                        throw WMFailure.noReadback
                    }
                    frames[id] = frame
                }
                sequence += 1
                return FrameSample(sequence: sequence, tick: Clock.now, frames: frames)
            } catch WMFailure.noReadback where Clock.now < timeout {
                // Read-only settling. Never replay a platform write.
                usleep(4_000)
            }
        } while true
    }

    func submit(_ request: PlacementRequest) throws {
        guard let target = windows[request.window], submitted[request.window] == nil else {
            throw WMFailure.identityChanged
        }
        try grant.check(target)
        submitted[request.window] = request
        if !order.contains(request.window) { order.append(request.window) }
        try target.setFrame(from: request.expected, to: request.desired) { try grant.check(target) }
    }

    func verified(_ result: FrameSample) {
        submitted.removeAll(keepingCapacity: true)
    }

    // Reverse only writes made here, using the original lifetime and the
    // post-release, on-screen frame. The incumbent restores its own tree.
    // A partial/unobservable restore never prevents the hand-back.
    func compensate() -> Int {
        guard grant.kind == .desktop else { return 0 }
        var unknown = 0
        for w in order.reversed() {
            guard let item = windows[w], item.lastSent != nil else { continue }
            do {
                try grant.check(item, cleaning: true)
                let before = try item.read(ServerCut(single: item.number))
                if !before.matches(item.snapshot) {
                    try item.setFrame(from: before, to: item.snapshot) {
                        try grant.check(item, cleaning: true)
                    }
                }
                guard try item.read(ServerCut(single: item.number)).matches(item.snapshot) else {
                    throw WMFailure.noReadback
                }
            } catch { unknown += 1 }
        }
        return unknown
    }
}
