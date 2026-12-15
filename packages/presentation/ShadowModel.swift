import DesktopCore
import ShadowPlanning
import WindowInventory

package enum ShadowSource: Equatable { case fixture, native }

// The draft is an owner-local planner session. Keep it separate from the
// simulator even for the synthetic sample. Neither a metric nor an observed
// display assignment can populate its hypothetical membership.
package final class ShadowModel {
    package let source: ShadowSource
    private var planner = ShadowSession()
    package var scene: ShadowScene { planner.scene }
    private(set) var metrics: [MetricReading] = []
    private(set) var now: Tick = 0
    private(set) var page = 0
    private(set) var framesPage = 0
    private(set) var refreshSequence = 0
    // Optional presentation-only index. Filtering changes neither draft
    // membership nor the full inventory used for identity and refusals.
    private var candidates: [ObservedWindow]?
    var filtered: Bool { candidates != nil }
    var listed: [ObservedWindow] { candidates ?? scene.snapshot?.windows ?? [] }
    private var applications: [ProcessIdentity: ObservedApplication] = [:]
    private var windows: [WindowID: ObservedWindow] = [:]
    static let windowsPerPage = 7
    static let framesPerPage = 3

    init(source: ShadowSource) {
        self.source = source
        if source == .fixture { receive(InventoryFixture.desktop()) }
    }

    var selection: [ObservedWindow] { scene.selected.compactMap { window($0) } }
    func window(_ id: WindowID) -> ObservedWindow? { windows[id] }
    func application(_ id: ProcessIdentity) -> ObservedApplication? { applications[id] }
    func name(_ window: ObservedWindow) -> String { application(window.app)?.name ?? "Unknown app" }

    func display(_ id: DisplayID?) -> ObservedDisplay? {
        scene.snapshot?.displays.first { $0.id == id }
    }

    var destination: ObservedDisplay? {
        display(scene.display) ?? scene.snapshot?.displays.first(where: \.main) ?? scene.snapshot?.displays.first
    }

    // Return whether an in-progress gesture or keyboard selection must be
    // discarded. Routine metric updates leave an unrelated press intact.
    @discardableResult
    func receive(_ observation: DesktopObservation) -> Bool {
        let before = scene
        let latest = max(now, observation.now)
        now = latest
        let inventory = observation.inventory.aged(at: latest)
        metrics = observation.metrics
        if before.snapshot != inventory {
            planner.observe(inventory, at: latest)
            indexSnapshot()
        }
        let prior = before.snapshot, next = scene.snapshot
        return before.phase != scene.phase || before.selected != scene.selected
            || prior?.revision != next?.revision || prior?.topology != next?.topology
            || prior?.stamp.epoch != next?.stamp.epoch || prior?.session != next?.session
            || prior?.quality != next?.quality || prior?.windows != next?.windows
            || prior?.displays != next?.displays || prior?.applications != next?.applications
            || prior?.issues != next?.issues || before.reason != scene.reason
    }

    func age(to time: Tick) -> Bool {
        guard source == .native, time >= now else { return false }
        now = time
        guard let snapshot = scene.snapshot, snapshot.coherent, !snapshot.isCurrent(at: time) else { return false }
        planner.observe(snapshot.aged(at: time), at: time)
        indexSnapshot()
        return true
    }

    private func indexSnapshot() {
        windows.removeAll(keepingCapacity: true)
        applications.removeAll(keepingCapacity: true)
        for item in scene.snapshot?.applications ?? [] { applications[item.id] = item }
        for item in scene.snapshot?.windows ?? [] { windows[item.id] = item }
        if filtered { candidates = currentCandidates() }
        changePage(by: 0, frames: false)
        changePage(by: 0, frames: true)
    }

    private func currentCandidates() -> [ObservedWindow] {
        guard let snapshot = scene.snapshot, snapshot.isCurrent(at: now) else { return [] }
        return snapshot.windows.filter(\.eligible)
    }

    func toggleCandidates() {
        candidates = filtered ? nil : currentCandidates()
        page = 0
    }

    // In the absence of another callback schedule a single expiry, never a
    // periodic repaint. Unavailable and expired records contribute no demand.
    var nextExpiry: Tick? {
        guard source == .native else { return nil }
        var deadline: Tick?
        func admit(_ start: Tick?, _ ttl: Tick) {
            guard let start, start <= now else { return }
            let end = start.addingReportingOverflow(ttl)
            guard !end.overflow, end.partialValue > now else { return }
            deadline = min(deadline ?? .max, end.partialValue)
        }
        if let snapshot = scene.snapshot, snapshot.coherent { admit(snapshot.sampledAt, snapshot.ttl) }
        for sample in metrics where sample.quality == .verified || sample.quality == .partial {
            admit(sample.sampledAt, sample.ttl)
        }
        return deadline
    }

    func quality(_ sample: MetricReading) -> Quality {
        guard sample.quality == .verified || sample.quality == .partial else { return sample.quality }
        guard let start = sample.sampledAt, now >= start, now - start < sample.ttl else { return .stale }
        return sample.quality
    }

    func reload() {
        if source == .fixture {
            planner = ShadowSession()
            candidates = nil
            page = 0
            framesPage = 0
            receive(InventoryFixture.desktop())
        } else {
            refreshSequence &+= 1
        }
    }

    func send(_ action: ShadowAction) {
        planner.send(action, at: now)
        if case .clear = action { framesPage = 0 }
        changePage(by: 0, frames: true)
    }

    func changePage(by delta: Int, frames: Bool) {
        if frames {
            let last = max(0, scene.rows.count - 1) / Self.framesPerPage
            framesPage = max(0, min(last, framesPage + delta))
        } else {
            let last = max(0, listed.count - 1) / Self.windowsPerPage
            page = max(0, min(last, page + delta))
        }
    }
}
