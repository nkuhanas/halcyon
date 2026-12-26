import AppKit
import BarSession
import DesktopCore
import DesktopProfile
import OwnerDesktop
import WindowPlanner

/// A managed window as the launcher sees it: window number, process and workspace.
struct RailWindow: Equatable, Sendable {
    let id: UInt64
    let pid: pid_t
    let slot: Int
    let floating: Bool
}

struct RailState: Equatable, Sendable {
    let visible: [Int]
    // The workspace each display draws, by display number.
    let shown: [UInt32: Int]
    let selected: Int
    let selection: ManagedWindow?
    let hoverMap: HoverMap
    let occupied: Set<Int>
    let hasFloatLayer: Bool
    var status: String
    let revision: UInt64
    let windows: [RailWindow]

    init(_ desk: OwnerDesk, _ status: String) {
        self.status = status
        selected = desk.selected
        selection = desk.selection
        hoverMap = HoverMap(desk)
        hasFloatLayer = FloatingPage(desk) != nil
        visible = desk.visible
        shown = Dictionary(uniqueKeysWithValues: desk.screens.compactMap { screen in
            desk.layout.visible[screen.panel.id].flatMap(Slot.number).map { (UInt32(screen.panel.number), $0) }
        })
        occupied = Set(desk.layout.trees.compactMap { id, tree in
            tree.members.isEmpty ? nil : Slot.number(id)
        })
        revision = desk.layout.version.revision
        windows = desk.members.compactMap { w in
            desk.home(w).flatMap { home in Slot.number(home).map {
                RailWindow(id: w.alias, pid: pid_t(w.process), slot: $0,
                           floating: desk.layout.trees[home]?.isFloating(w.id) == true)
            } }
        }.sorted { $0.id < $1.id }
    }
}

extension DeskTrace {
    package init(_ desk: OwnerDesk) {
        self.init(selected: desk.selected, shown: desk.visible, focus: desk.selection?.alias, windows: desk.members.sorted { $0.alias < $1.alias }.map { w in
            let home = desk.home(w)
            return Window(window: w.alias, pid: w.process, slot: home.flatMap(Slot.number),
                          floating: home.flatMap { desk.layout.trees[$0]?.isFloating(w.id) } ?? false,
                          visible: desk.exposed(w))
        })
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
    private var grant: Grant?
    var port: NativeFrames?
    var transactions: Transactions?
    private var checkpoints: Checkpoints?
    var homeRetries = HomeRetries()
    var generation: UInt64 = 0
    var known = Set<UInt32>()
    var freshWindows = FreshWindows()
    var retiredWindows = RetiredWindows()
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
    /// The last owner commands, newest last, for `status --json`.
    var trail: [CommandTrace] = []
    var departed: [DepartureTrace] = []
    var releasedLive = 0
    var trace = WindowTrace()
    var traces: TraceWriter?
    /// Empty backdrops, by when each was first seen, and how often each was moved.
    var sheets: [UInt32: UInt64] = [:]
    var sheetMoves: [UInt32: Int] = [:]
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
        guard LoginWM.installedParent(parent) else { throw TrialError.lease }
        guard NativeWindow.trusted else { throw TrialError.access }
        try lock.ensure(.preparing)
        try topology.validate()
        _ = try topology.newDesktop()
        try Wire.report(.ready(screens: topology.screens.count))
    }

    func waitForRelease() throws {
        guard let lock = guardFile, case .begin = try Wire.next(until: Clock.now + 6 * Clock.second) else {
            throw TrialError.cancelled
        }
        grant = try Grant(peer: parent, interlock: lock, displays: topology, fences: fences)
    }

    func start() throws -> RailState? {
        guard let grant else { throw TrialError.lease }
        try grant.check()
        let frames = NativeFrames(grant)
        port = frames
        let cache = try Checkpoints()
        checkpoints = cache
        let history = WindowTrace.url(beside: cache.url)
        traces = TraceWriter(history)
        // Keep what the last worker saw. Its unmanaged windows are asked again.
        trace.commands = WindowTrace.read(history)?.commands ?? []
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

    func check() throws {
        guard let grant else { throw TrialError.lease }
        try grant.check()
    }

    func sample(outline: OutlineHealth?, observedStream: Bool) -> WriterReceipt? {
        guard let tx = transactions, !tx.uncertain else { return nil }
        launches.input = fences.inbox.launchInput
        launches.discovery = discovery.summary
        return WriterReceipt(writes: tx.writes, frames: tx.commits, visibleSplits: tx.visibleSplits,
                             input: timings.report, stream: observedStream, launches: launches, tiling: tiling.report,
                             hover: hoverCosts.summary, navigation: fences.inbox.counts, recovery: tx.recovery,
                             floating: floatOrder.summary, closes: closes.counts, refusals: refusals,
                             outline: outline, unmatched: tx.pendingHomes.count, checkpointFailed: checkpoints?.failed,
                             heldArrivals: admissions.count > 0 ? admissions.count : nil,
                             held: admissions.count > 0 ? admissions.traces : nil,
                             trail: trail.isEmpty ? nil : trail, desk: DeskTrace(tx.desk),
                             departed: departed.isEmpty ? nil : departed, releasedLive: releasedLive)
    }

    func close(_ failure: TrialError?, observedStream: Bool, endedBy: EndReason) {
        closes.finish()
        let unmatched = transactions?.pendingHomes.count
        let recovery = transactions?.recovery
        let interrupted = transactions?.uncertain == true
        let acquired = transactions != nil
        let frames = transactions?.commits ?? 0
        let splits = transactions?.visibleSplits ?? 0
        let writes = transactions?.writes ?? 0
        checkpoints?.flush(holding: admissions)
        traces?.flush()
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
                                    hover: hoverCosts.summary,
                                    navigation: fences.inbox.counts, recovery: recovery,
                                    floating: floatOrder.summary, closes: closes.counts, refusals: refusals,
                                    unmatched: unmatched, checkpointFailed: checkpoints?.failed,
                                    heldArrivals: admissions.count > 0 ? admissions.count : nil,
                             held: admissions.count > 0 ? admissions.traces : nil,
                                    trail: trail.suffix(6), departed: departed.isEmpty ? nil : departed, releasedLive: releasedLive)
        try? Channel.send(Wire.encode(sample: receipt, as: Progress.finished), to: STDOUT_FILENO)
    }
}
