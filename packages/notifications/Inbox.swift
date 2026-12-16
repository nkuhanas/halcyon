import Foundation
import HalcyonActivity
import HalcyonEvents
import HalcyonUI
import Observation

/// Recent history and transient attention have deliberately different lifetimes.
/// Losing an alert never discards its diagnostic record. A resync cannot replay it.
package struct Timeline: Equatable, Sendable {
    package enum Status: Equatable, Sendable { case loading, current, incomplete, unavailable }
    package static let limit = 96
    package private(set) var rows = [ActivityLine]() // newest first
    package private(set) var status: Status = .loading
    package init() {}

    mutating func accept(_ packet: ActivityDelivery) {
        let incoming = packet.snapshot.entries.reversed().map(ActivityLine.init)
        let existing = packet.kind == .delta ? rows : []
        let updated = Array((incoming + existing).lazy.filter { $0.item.timeMS >= packet.cutoffMS }.prefix(Self.limit))
        if updated != rows { rows = updated }
        let missing = packet.gap || updated.contains { $0.item.event == .dropped }
        status = missing || (packet.kind == .delta && status == .incomplete) ? .incomplete : .current
    }

    mutating func failed() {
        // Retain the last projection for a successful delta at the old cursor.
        // It is hidden in the unavailable state.
        status = .unavailable
    }
}

/// Delay recoverable incidents, replace repeated failures and drop queued
/// presentations on any discontinuity. Policy has no access to windows or I/O.
package struct BannerPolicy {
    private struct Incident: Hashable {
        let app: Product
        let event: ActivityEvent
    }
    private var lane = PresentationLane<Incident, ActivityLine>(capacity: 4)
    package var visible: ActivityLine? { lane.visible?.content }
    package var nextChange: ContinuousClock.Instant? { lane.nextChange }
    package var count: Int { lane.count }
    package init() {}

    package mutating func clear() { lane.clear() }
    package mutating func advance(to now: ContinuousClock.Instant) { lane.advance(to: now) }

    package mutating func accept(_ packet: ActivityDelivery, now: ContinuousClock.Instant, wallMS: Int64) {
        guard packet.kind == .delta, !packet.gap else { clear(); return }
        lane.advance(to: now)
        for entry in packet.snapshot.entries {
            let line = ActivityLine(entry)
            let item = line.item
            if item.event == .dropped { clear(); continue }
            // Capture provides its own interactive status and recovery card.
            if item.app == .capture {
                if item.event == .started || item.event == .recordingStarted { clear() }
                continue
            }
            let key = Incident(app: item.app, event: item.event)
            if !line.issue {
                if item.reason == .repaired { lane.withdraw(key, now: now) }
                if item.event == .ready || item.event == .recovered {
                    lane.withdraw(Incident(app: item.app, event: .interrupted), now: now)
                }
                continue
            }
            let (age, invalid) = wallMS.subtractingReportingOverflow(item.timeMS)
            guard !invalid, (0..<10_000).contains(age) else { continue }
            let grace: Duration
            if item.level == .error || item.level == .crash { grace = .zero }
            else if item.event == .workspaceFeed || item.event == .interrupted || item.event == .displayGuard {
                grace = .seconds(6)
            } else { continue }
            lane.submit(line, key: key, now: now, after: grace, duration: .seconds(6),
                        expires: now + .milliseconds(16_000 - age))
        }
    }
}

/// One bounded resolver for the entire bar, independent of screen count.
/// A single scheduled deadline serves every pending presentation.
@Observable @MainActor
package final class Inbox {
    package enum Connection: String, Sendable {
        case paused, loading, live, snapshot, gap, unavailable
    }

    package private(set) var timeline = Timeline()
    package private(set) var banner: ActivityLine?
    package private(set) var subscribed = false
    package private(set) var muted = false
    // Count observed nonempty batches without exporting a cursor or event data.
    @ObservationIgnored package private(set) var batches: UInt64 = 0
    @ObservationIgnored private var policy = BannerPolicy()
    @ObservationIgnored private let feed: EventFeed<ActivityCursor, ActivityDelivery>
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var deadline: ContinuousClock.Instant?
    @ObservationIgnored private var presented = false
    @ObservationIgnored private var active = false
    @ObservationIgnored private var canInterrupt: @MainActor () -> Bool = { false }

    package init(journal: Journal, signal: EventSignal = EventSignal(.activity)) {
        feed = journal.feed(limit: Timeline.limit, signal: signal)
    }

    package var connection: Connection {
        guard active else { return .paused }
        switch timeline.status {
        case .loading: return .loading
        case .unavailable: return .unavailable
        case .incomplete: return .gap
        case .current: return subscribed ? .live : .snapshot
        }
    }

    package func start(allowBanner: @escaping @MainActor () -> Bool) {
        stop()
        active = true
        canInterrupt = allowBanner
        subscribed = feed.start { [weak self] result in self?.update(result) }
    }

    package func stop() {
        active = false
        feed.stop()
        suppress()
        canInterrupt = { false }
        presented = false
        subscribed = false
        timeline = Timeline()
    }

    package func setPresented(_ visible: Bool) {
        presented = visible
        if visible { suppress(); feed.refresh() }
    }

    package func setMuted(_ value: Bool) {
        muted = value
        if value { suppress() }
    }

    package func suppress() {
        policy.clear()
        timer?.cancel()
        timer = nil
        deadline = nil
        if banner != nil { banner = nil }
    }

    private func update(_ result: Result<ActivityDelivery, any Error>) {
        switch result {
        case .failure:
            timeline.failed()
            suppress()
        case .success(let packet):
            if packet.kind == .delta && !packet.snapshot.entries.isEmpty { batches &+= 1 }
            let wasUnavailable = timeline.status == .unavailable
            let old = timeline
            var next = old
            next.accept(packet)
            if next != old { timeline = next }
            guard !wasUnavailable, eligible else { suppress(); return }
            policy.accept(packet, now: .now, wallMS: ActivityItem.now)
            publish()
        }
    }

    private var eligible: Bool { active && !presented && !muted && subscribed }

    private func publish() {
        if policy.count > 0 && (!eligible || !canInterrupt()) { suppress(); return }
        if banner != policy.visible { banner = policy.visible }
        let next = policy.nextChange
        guard next != deadline else { return }
        timer?.cancel()
        timer = nil
        deadline = next
        guard let next else { return }
        timer = Task { [weak self] in
            do { try await Task.sleep(until: next, clock: .continuous) } catch { return }
            guard !Task.isCancelled, let self, self.active, self.deadline == next else { return }
            self.deadline = nil
            self.timer = nil
            self.policy.advance(to: .now)
            self.publish()
        }
    }

    isolated deinit { stop() }
}
