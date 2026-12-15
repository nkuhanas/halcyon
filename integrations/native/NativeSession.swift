import Darwin
import DesktopCore
import Dispatch
import Foundation
import WindowInventory

package enum SourceSignal: Sendable {
    case inventory, displays, gap, sleep, sessionLost
    case lifetime(Int32)
    case metrics(Set<RailModule>)
}

@MainActor
package protocol ObservationSource: AnyObject {
    var clock: Tick { get }
    func install(_ onChange: @escaping @MainActor @Sendable (SourceSignal) -> Void)
    func readInventory(at now: Tick, _ receive: @escaping @MainActor @Sendable (InventoryEvidence) -> Void)
    func readMetrics(_ request: RailRequest, _ receive: @escaping @MainActor @Sendable ([MetricReading]) -> Void)
    func detach()
    func setDemand(_ modules: Set<RailModule>)
}

// The session's single owner serializes admission, coherent publication, gaps,
// TTLs and completion. The native adapters execute AX and telemetry off-owner.
// No source registers, reads permissions or starts a timer on construction.
@MainActor
package final class NativeSession {
    package nonisolated static var now: Tick { clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) }

    private struct Flight {
        let token: UInt64
        let stamp: Stamp
        let deadline: Tick
        var changes = 0
        var expired = false
    }

    private static let refreshPeriod: Tick = 2_000_000_000
    // Quiet desktop changes need one short turn to combine related hints.
    // Sustained changes and in-flight retries retain the longer cooldown.
    private static let firstHintDelay: Tick = 2_000_000
    private static let cooldown: Tick = 120_000_000
    private static let watchdog: Tick = 1_200_000_000
    private let source: any ObservationSource
    private let automatic: Bool
    private let deliver: @MainActor (DesktopObservation) -> Void
    private var demand = Set(RailModule.allCases)
    private var enabled = false
    private var session: SessionID?
    private var owner = InventoryReducer(session: SessionID("inactive"))
    private var rail = SharedRail()
    private var timer: DispatchSourceTimer?
    private var flight: Flight?
    private var serial: UInt64 = 0
    // Expiring the public sample must not release the worker reservation.
    // A stalled worker cannot admit another job until it actually returns.
    private var metricFlight: RailRequest?
    private var metricDeadline: Tick?
    private var metricExpiration: Tick?
    private var retryAvailable = true
    private var inventoryDue: Tick = 0
    private var hintsAllowedAt: Tick = 0
    private var requested = false
    private var buffered = 0
    package var active: Bool { session != nil }

    package convenience init(deliver: @escaping @MainActor (DesktopObservation) -> Void) {
        self.init(source: NativeSources(), automatic: true, deliver: deliver)
    }

    // Injected adapters share the exact admission path. The manual driver
    // advances logical time explicitly and never runs a host timer.
    package init(
        source: any ObservationSource, automatic: Bool = false,
        deliver: @escaping @MainActor (DesktopObservation) -> Void
    ) {
        self.source = source
        self.automatic = automatic
        self.deliver = deliver
    }

    isolated deinit { stop() }

    package func start() {
        enabled = true
        guard !active, !demand.isEmpty else { return }
        let id = SessionID(UUID().uuidString)
        session = id
        owner = InventoryReducer(session: id)
        rail = SharedRail()
        rail.subscribe(demand, consumer: 1)
        retryAvailable = true
        requested = false
        buffered = 0
        inventoryDue = source.clock
        hintsAllowedAt = 0
        if automatic {
            let timer = DispatchSource.makeTimerSource(queue: .main)
            timer.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.advance() }
            }
            timer.activate()
            self.timer = timer
        }
        // Install the invalidation path before asking for the first seed.
        source.install { [weak self] signal in
            guard let self, self.session == id else { return }
            self.signal(signal)
        }
        guard session == id else { return }
        source.setDemand(demand)
        advance()
    }

    package func setDemand(_ modules: Set<RailModule>) {
        guard demand != modules else { return }
        demand = modules
        guard enabled else { return }
        if demand.isEmpty { detach() }
        else if active {
            rail.subscribe(modules, consumer: 1)
            source.setDemand(modules)
            advance()
            emit()
        } else { start() }
    }

    package func refresh() {
        guard active else { return }
        if flight != nil { requested = true }
        else { inventoryDue = source.clock }
        rail.invalidate(demand)
        advance()
    }

    package func stop() {
        enabled = false
        detach()
    }

    private func detach() {
        guard active else { return }
        session = nil
        timer?.cancel()
        timer = nil
        flight = nil
        metricFlight = nil
        metricDeadline = nil
        metricExpiration = nil
        source.detach()
        rail = SharedRail()
        owner = InventoryReducer(session: SessionID("inactive"))
    }

    private func signal(_ hint: SourceSignal) {
        let now = source.clock
        switch hint {
        case .sleep, .sessionLost:
            let reason: InventoryIssue
            if case .sleep = hint { reason = .sleeping } else { reason = .inactive }
            owner.gap(reason)
            let final = DesktopObservation(inventory: owner.snapshot, metrics: [], now: now)
            stop()
            deliver(final)
            return
        case .metrics(let modules):
            guard !modules.isDisjoint(with: demand) else { return }
            rail.invalidate(modules)
            emit()
            advance()
            return
        case .inventory, .lifetime, .displays, .gap:
            let current = owner.snapshot.coherent
            buffered = min(65, buffered + 1)
            if case .gap = hint { buffered = 65 }
            if case .displays = hint { buffered = 65 }
            let gap = buffered == 65 && !owner.snapshot.issues.contains(.sourceGap)
            if gap {
                owner.gap()
            } else if case .lifetime(let pid) = hint, buffered < 65 {
                owner.invalidate(process: pid)
            } else if current {
                owner.invalidate()
            }
            if flight != nil { flight?.changes = buffered }
            else if current {
                // Only the first hint against a coherent cut gets a fast
                // refresh. More hints must respect a failed sweep's backoff.
                let next = max(hintsAllowedAt, now + Self.firstHintDelay)
                inventoryDue = min(inventoryDue, next)
            }
            if current || gap {
                emit()
                arm()
            }
        }
    }

    package func advance() {
        guard let id = session else { return }
        let now = source.clock
        var changed = metricExpiration.map { now >= $0 } ?? false
        if owner.snapshot.coherent && !owner.snapshot.isCurrent(at: now) {
            owner.invalidate(.stale)
            changed = true
        }
        if let job = flight, !job.expired, now >= job.deadline {
            flight?.expired = true
            owner.invalidate(.timedOut)
            changed = true
        }
        if let limit = metricDeadline, now >= limit, let request = rail.pending {
            metricDeadline = nil
            _ = rail.finish(request, readings: [], at: now)
            changed = true
        }
        if flight == nil, inventoryDue <= now, serial < .max, let stamp = owner.next {
            buffered = 0
            serial += 1
            let token = serial
            flight = Flight(token: token, stamp: stamp, deadline: now + Self.watchdog)
            source.readInventory(at: now) { [weak self] evidence in
                guard let self, self.session == id else { return }
                self.resolve(token, evidence)
            }
        }
        if metricFlight == nil, let request = rail.begin(at: now) {
            metricFlight = request
            metricDeadline = now + Self.watchdog
            source.readMetrics(request) { [weak self] readings in
                guard let self, self.session == id, self.metricFlight == request else { return }
                self.metricFlight = nil
                let end = self.source.clock
                let fresh = end < (self.metricDeadline ?? 0)
                self.metricDeadline = nil
                if self.rail.finish(request, readings: fresh ? readings : [], at: end) {
                    self.emit()
                }
                self.arm()
            }
        }
        if changed { emit() }
        arm()
    }

    private func resolve(_ token: UInt64, _ evidence: InventoryEvidence) {
        guard let current = flight, current.token == token else { return }
        flight = nil
        let now = source.clock
        let accepted: Bool
        if current.expired || now >= current.deadline {
            owner.invalidate(.timedOut)
            accepted = false
        } else if current.changes > 0 {
            // A hint during the sweep, even before our first seed, makes the
            // cut unusable. Never present a coherent half-old inventory.
            if !owner.snapshot.issues.contains(.sourceGap) { owner.invalidate() }
            accepted = false
        } else {
            accepted = owner.commit(evidence, stamp: current.stamp, at: now)
        }
        // Pay the spacing cost after an actual result, not after the next
        // notification. No signal can shorten a failed sweep’s retry budget.
        hintsAllowedAt = now + Self.cooldown
        if requested || (!accepted && retryAvailable) {
            inventoryDue = hintsAllowedAt
            retryAvailable = false
        } else {
            inventoryDue = now + Self.refreshPeriod
            retryAvailable = true
        }
        requested = false
        buffered = 0
        emit()
        arm()
    }

    private func emit() {
        guard active else { return }
        let now = source.clock
        metricExpiration = rail.nextExpiration(after: now)
        deliver(DesktopObservation(
            inventory: owner.snapshot, metrics: rail.readings(for: 1, at: now), now: now))
    }

    private func arm() {
        guard let timer, active else { return }
        var deadline = metricFlight == nil ? (rail.nextDue ?? Tick.max) : (metricDeadline ?? Tick.max)
        deadline = min(deadline, metricExpiration ?? Tick.max)
        if let job = flight {
            if !job.expired { deadline = min(deadline, job.deadline) }
        } else { deadline = min(deadline, inventoryDue) }
        if owner.snapshot.coherent {
            deadline = min(deadline, owner.snapshot.sampledAt + owner.snapshot.ttl)
        }
        let now = source.clock
        if deadline == .max { timer.schedule(deadline: .distantFuture) }
        else {
            let delta = deadline > now ? deadline - now : 0
            let urgent = flight == nil && deadline == inventoryDue && delta <= Self.firstHintDelay
            timer.schedule(deadline: .now() + .nanoseconds(Int(clamping: delta)),
                           leeway: .milliseconds(urgent ? 1 : 20))
        }
    }
}
