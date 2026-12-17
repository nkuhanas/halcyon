import AppKit
import BarSession
import DesktopCore
import DesktopProfile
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
    private var initial: Inventory?
    private var grant: Grant?
    var port: NativeFrames?
    var transactions: Transactions?
    private var checkpoints: Checkpoints?
    var homeRetries = HomeRetries()
    var generation: UInt64 = 0
    var known = Set<UInt32>()
    var freshWindows = FreshWindows()
    var lastDiscovery: pid_t?
    var discovery = DiscoveryCosts()
    var admissions: AdmissionHolds
    var departures = Departures()
    var launching: LaunchOrigin?
    var arrival: LaunchMatch? {
        didSet {
            let launch = arrival.flatMap(LandingLaunch.init)
            fences.landingLaunch.withLock { $0 = launch }
        }
    }
    struct PendingCandidate {
        let first: UInt64
        let pid: pid_t
        let sibling: SiblingOrigin?
        let newFloat: WorkspaceFloatOrigin?
    }
    var pendingCandidates: [UInt32: PendingCandidate] = [:]
    var deferredCandidates: [UInt32: DeferredWindow] = [:]
    var launchProbe = WindowProbe()
    var closes = CloseWatch()
    var closeFocus: CloseFocus?
    var streamFit = StreamFit()
    let pointerOwnsFocus = ProfileSnapshot.installed?.profile.focusFollowsPointer == true
    var refusals = Refusals()
    var recheckAt: UInt64?
    var focusShieldUntil: UInt64 = 0
    var timings = OwnerTimings()
    var hoverCosts = HoverCosts()
    var tiling = TilingTimings()
    var launches = LaunchCounts()
    var floatOrder = FloatingOrder()
    var layers = LayerReconciliation()

    init(_ order: Commission, _ parent: Lifetime, _ topology: DisplayCut, _ fences: Fences) {
        self.order = order
        self.parent = parent
        admissions = AdmissionHolds(guardian: parent.pid, birth: parent.birth)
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
            if !IndependentStart.absent {
                guard try Incumbent().mode() == .disabled else { throw TrialError.lost }
            }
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
              order.resident, order.accepts(deadline, now: Clock.now) else {
            throw TrialError.cancelled
        }
        grant = try Grant(order, peer: parent, interlock: lock,
                          displays: topology, until: deadline, fences: fences)
        return deadline
    }

    func start() throws -> RailState? {
        guard let grant else { throw TrialError.lease }
        try grant.check()
        let frames = NativeFrames(grant)
        port = frames
        let cache = try Checkpoints()
        checkpoints = cache
        if order.independent {
            let desk: OwnerDesk
            var gaps: [NativeLedger.Gap] = []
            let checkpoint = NativeLedger.read(cache.url, login: cache.login)
            if let ledger = checkpoint {
                admissions = ledger.admissions(guardian: parent.pid, birth: parent.birth)
                let result = try ledger.matching(topology, generation: &generation)
                let matches = result.matches
                gaps = result.gaps
                let page = try ledger.page(screens: topology.screens, banks: topology.banks)
                for (window, _) in matches {
                    try frames.admit(window)
                    known.insert(window.number)
                }
                let homes = matches.map { $0.1 }
                let focused = front(frames)?.id
                let selection = homes.first { $0.slot == page.selected && $0.window == focused }?.window
                desk = try OwnerDesk(session: topology.session, screens: topology.screens,
                                     visible: page.visible, selected: page.selected, adopting: homes, focused: selection,
                                     banks: topology.banks, rememberedSlots: page.remembered)
            } else {
                guard ForegroundGuard.current != .stream else { throw TrialError.remoteInput }
                desk = try topology.newDesktop()
            }
            let run = Transactions(desk, frames)
            transactions = run
            run.checkpoint = cache.submit
            try run.rejoin(following: checkpoint, gaps: gaps)
            return RailState(run.desk, "Native WM")
        }
        guard let initial else { throw TrialError.lease }
        let stable = try settled(initial)
        for item in initial.residents.values {
            _ = try item.read(stable)
            try frames.admit(item)
            generation = max(generation, item.id.id.generation)
        }
        known = Set(stable.rows.keys)
        let run = try Transactions(initial.proposed(stable), frames)
        transactions = run
        run.checkpoint = cache.submit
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

    func check() throws {
        guard let grant else { throw TrialError.lease }
        try grant.check()
    }

    func sample(outline: OutlineHealth?, observedStream: Bool) -> WriterReceipt? {
        guard let tx = transactions, !tx.uncertain, order.resident else { return nil }
        launches.input = fences.inbox.launchInput
        launches.discovery = discovery.summary
        return WriterReceipt(writes: tx.writes, frames: tx.commits, visibleSplits: tx.visibleSplits,
                             input: timings.report, stream: observedStream, launches: launches, tiling: tiling.report,
                             hover: hoverCosts.summary, navigation: fences.inbox.counts, recovery: tx.recovery,
                             floating: floatOrder.summary, closes: closes.counts, refusals: refusals,
                             outline: outline, unmatched: tx.pendingHomes.count, checkpointFailed: checkpoints?.failed,
                             heldArrivals: admissions.count > 0 ? admissions.count : nil)
    }

    func close(_ failure: TrialError?, observedStream: Bool, endedBy: EndReason) {
        floatOrder.interrupt()
        closes.finish()
        let unmatched = transactions?.pendingHomes.count
        let recovery = transactions?.recovery
        let interrupted = transactions?.uncertain == true
        let acquired = transactions != nil
        let frames = transactions?.commits ?? 0
        let splits = transactions?.visibleSplits ?? 0
        let writes = transactions?.writes ?? 0
        checkpoints?.flush(holding: admissions)
        transactions = nil
        port = nil
        grant = nil
        guard acquired else {
            try? Wire.report(.failed(failure ?? .cancelled))
            return
        }
        if launching == nil && arrival == nil { launches.awaiting = nil }
        launches.input = fences.inbox.launchInput
        launches.discovery = discovery.summary
        let receipt = WriterReceipt(writes: writes, frames: frames, visibleSplits: splits, input: timings.report,
                                    stream: observedStream, interrupted: interrupted,
                                    failure: failure,
                                    launches: launches, endedBy: endedBy, tiling: tiling.report,
                                    hover: order.kind == .desktop ? hoverCosts.summary : nil,
                                    navigation: order.kind == .desktop ? fences.inbox.counts : nil, recovery: recovery,
                                    floating: floatOrder.summary, closes: closes.counts, refusals: refusals,
                                    unmatched: unmatched, checkpointFailed: checkpoints?.failed,
                                    heldArrivals: admissions.count > 0 ? admissions.count : nil)
        try? Wire.report(.finished(receipt))
    }
}
