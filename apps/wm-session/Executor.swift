import AppKit
import BarSession
import DesktopCore
import OwnerDesktop
import WindowPlanner

struct RailState: Equatable, Sendable {
    let visible: [Int]
    let selected: Int
    let selection: ManagedWindow?
    let hoverMap: HoverMap
    let occupied: Set<Int>
    let hasFloatLayer: Bool
    var status: String
    let revision: UInt64

    init(_ desk: OwnerDesk, _ status: String) {
        self.status = status
        selected = desk.selected
        selection = desk.selection
        hoverMap = HoverMap(desk)
        hasFloatLayer = FloatingPage(desk) != nil
        visible = desk.visible
        occupied = Set(desk.layout.trees.compactMap { id, tree in
            tree.members.isEmpty ? nil : Slot.number(id)
        })
        revision = desk.layout.version.revision
    }
}

// AX can block. The Cocoa event loop never performs a read or a write.
// The one serial execution lane owns both the ledger and all element refs.
actor Executor {
    nonisolated private let queue = DispatchSerialQueue(label: "halcyon.wm.placement", qos: .userInteractive)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
    let parent: Lifetime
    let topology: DisplayCut
    let fences: Fences
    let order: Commission
    private var guardFile: Interlock?
    private var vendor: Incumbent?
    private var initial: Inventory?
    private var grant: Grant?
    var port: NativeFrames?
    var transactions: Transactions?
    private var examples: (ManagedWindow, ManagedWindow)?
    var generation: UInt64 = 0
    var known = Set<UInt32>()
    var departures = Departures()
    var launching: LaunchOrigin?
    var arrival: LaunchMatch? {
        didSet {
            let launch = arrival.flatMap(LandingLaunch.init)
            fences.landingLaunch.withLock { $0 = launch }
        }
    }
    var pendingCandidates: [UInt32: UInt64] = [:]
    var launchProbe = WindowProbe()
    var closeProbe = WindowProbe()
    var closingWindow: ManagedWindow?
    var unconfirmedClose = false
    var recheckAt: UInt64?
    var focusShieldUntil: UInt64 = 0
    var timings = OwnerTimings()
    var hoverCosts = HoverCosts()
    var tiling = TilingTimings()
    var launches = LaunchCounts()
    var floatOrder = FloatingOrder()

    init(_ order: Commission, _ parent: Lifetime, _ topology: DisplayCut, _ fences: Fences) {
        self.order = order
        self.parent = parent
        self.topology = topology
        self.fences = fences
    }

    func prepare() throws {
        let lock = try Interlock()
        try lock.enter(order.session)
        guardFile = lock
        guard order.valid, !order.resident || LoginWM.installedParent(parent) else { throw TrialError.lease }
        if order.independent {
            guard order.session.hasSuffix("/0/0"), NativeWindow.trusted else { throw TrialError.access }
            try IndependentStart.exclusive()
            try lock.ensure(.preparing)
            try topology.validate()
            _ = try topology.newDesktop()
            try Wire.report(.ready(screens: topology.screens.count, joined: 0))
            return
        }
        let owner = try Incumbent()
        guard order.session.hasSuffix("/\(owner.lifetime.pid)/\(owner.lifetime.birth)") else {
            throw TrialError.process
        }
        vendor = owner
        let inventory = try Inventory(displays: topology)
        initial = inventory
        _ = try inventory.proposed(ServerCut())
        try lock.ensure(.preparing)
        guard try owner.mode() == .enabled, parent.current,
              !fences.cancelled.load(ordering: .acquiring) else { throw TrialError.lost }
        try Wire.report(.ready(screens: topology.screens.count, joined: inventory.residents.count))
    }

    func waitForRelease() throws -> UInt64 {
        guard let lock = guardFile,
              case .begin(let deadline) = try Wire.next(until: Clock.now + 6 * Clock.second),
              order.accepts(deadline, now: Clock.now) else {
            throw TrialError.cancelled
        }
        grant = try Grant(order, peer: parent, interlock: lock, vendor: vendor,
                          displays: topology, until: deadline, fences: fences)
        return deadline
    }

    func start() throws -> RailState? {
        guard let grant else { throw TrialError.lease }
        try grant.check()
        let frames = NativeFrames(grant)
        port = frames
        if order.independent {
            let run = try Transactions(topology.newDesktop(), frames)
            transactions = run
            try run.apply(.acquire)
            return RailState(run.desk, "Native WM")
        }
        guard let initial else { throw TrialError.lease }
        if let fixture = grant.fixture {
            guard initial.front?.pid == NSWorkspace.shared.frontmostApplication?.processIdentifier else {
                throw WMFailure.focusChanged
            }
            let (a, b) = try makeSamples(fixture)
            try frames.admit(a)
            try frames.admit(b)
            examples = (a.id, b.id)
            let desk = try OwnerDesk(session: topology.session, screens: topology.screens,
                                     visible: topology.screens.count == 1 ? [1] : [1, 11], selected: 1,
                                     adopting: [Resident(a.id, slot: 1, frame: a.initial)], focused: nil)
            transactions = Transactions(desk, frames)
            return nil
        }
        let stable = try settled(initial)
        for item in initial.residents.values {
            item.snapshot = try item.read(stable)
            try frames.admit(item)
            generation = max(generation, item.id.id.generation)
        }
        known = Set(stable.rows.keys)
        let run = try Transactions(initial.proposed(stable), frames)
        transactions = run
        try run.apply(.acquire)
        return RailState(run.desk, "Native WM")
    }

    private func settled(_ initial: Inventory) throws -> ServerCut {
        let deadline = Clock.now + 800 * Clock.ms
        var prior: [UInt32: Rect] = [:]
        repeat {
            try port?.authorized()
            let server = try ServerCut()
            do {
                var frames: [UInt32: Rect] = [:]
                for item in initial.residents.values {
                    let frame = try item.read(server)
                    if Screen.parked(frame, on: topology.screens) { throw WMFailure.noReadback }
                    frames[item.number] = frame
                }
                if prior == frames { return server }
                prior = frames
            } catch WMFailure.noReadback { prior.removeAll() }
            usleep(25_000)
        } while Clock.now < deadline
        throw TrialError.inventory
    }

    private func makeSamples(_ life: Lifetime) throws -> (NativeWindow, NativeWindow) {
        let end = Clock.now + 1_200 * Clock.ms
        repeat {
            try port?.authorized()
            let server = try ServerCut()
            let candidates = (server.byPID[life.pid] ?? []).filter {
                $0.onScreen && $0.layer == 0 && $0.frame.width > 200 && $0.frame.height > 200
            }.sorted { $0.frame.x < $1.frame.x }
            if candidates.count == 2, let handles = try? NativeWindow.windows(life), handles.count == 2 {
                let pair = try candidates.enumerated().map { i, row in
                    try NativeWindow(row, server, topology.session, generation: UInt64(i + 1),
                                     life: life, handles: handles)
                }
                return (pair[0], pair[1])
            }
            usleep(20_000)
        } while Clock.now < end
        throw TrialError.fixture
    }

    func step(_ step: ProofStep) throws -> RailState {
        guard order.kind == .proof, let examples, let transactions, let initial,
              initial.front?.pid == NSWorkspace.shared.frontmostApplication?.processIdentifier else {
            throw WMFailure.focusChanged
        }
        let start = Clock.now
        let result = try transactions.apply(step.edit(examples.0, examples.1))
        let us = (Clock.now - start) / 1_000
        guard result.changed > 0, initial.front?.pid == NSWorkspace.shared.frontmostApplication?.processIdentifier
        else { throw TrialError.unverified }
        try Wire.report(.verified(step, changed: result.changed, microseconds: us))
        return RailState(transactions.desk, "Verified · \(step.rawValue)")
    }

    func check() throws {
        guard let grant else { throw TrialError.lease }
        try grant.check()
    }

    func sample() -> WriterReceipt? {
        guard let tx = transactions, !tx.uncertain, order.resident else { return nil }
        launches.input = fences.inbox.launchInput
        return WriterReceipt(writes: tx.writes, frames: tx.commits, visibleSplits: tx.visibleSplits,
                             input: timings.report, launches: launches, tiling: tiling.report,
                             hover: hoverCosts.summary, navigation: fences.inbox.counts, recovery: tx.recovery,
                             floating: floatOrder.summary)
    }

    func close(_ failure: TrialError?, observedStream: Bool, endedBy: EndReason) {
        floatOrder.interrupt()
        let recovery = transactions?.recovery
        let interrupted = transactions?.uncertain == true
        let cleanup = port?.compensate() ?? ReturnReport()
        let acquired = transactions != nil
        let frames = transactions?.commits ?? 0
        let splits = transactions?.visibleSplits ?? 0
        let writes = transactions?.writes ?? 0
        transactions = nil
        port = nil
        grant?.monitor?.stop()
        grant = nil
        if let lock = guardFile, !parent.current || getppid() != parent.pid {
            // The guardian itself died. This lane has surrendered all handles
            // and is still holding the writer lock. Take the abandoned guard
            // lock too before attempting a last-resort return.
            if let vendor {
                try? lock.recover(pid: vendor.lifetime.pid, birth: vendor.lifetime.birth) { try vendor.resume() }
            } else if order.independent {
                try? lock.recover(pid: 0, birth: 0) { try IndependentStart().resume() }
            }
        }
        guard acquired else {
            try? Wire.report(.failed(failure ?? .cancelled))
            return
        }
        if launching == nil && arrival == nil { launches.awaiting = nil }
        launches.input = fences.inbox.launchInput
        let receipt = WriterReceipt(writes: writes, frames: frames, visibleSplits: splits, input: timings.report,
                                    stream: observedStream, interrupted: interrupted, cleanup: cleanup,
                                    failure: failure ?? (unconfirmedClose ? .unconfirmedClose : nil),
                                    launches: launches, endedBy: endedBy, tiling: tiling.report,
                                    hover: order.kind == .desktop ? hoverCosts.summary : nil,
                                    navigation: order.kind == .desktop ? fences.inbox.counts : nil, recovery: recovery,
                                    floating: floatOrder.summary)
        try? Wire.report(.finished(receipt))
    }
}
