import DesktopCore
import Foundation
import LocalSystem

// All transitions, deadlines and hints run on the owner lane. The port only forwards
// commands and bounded evidence. Nothing in a reducer commit waits on the provider.
package final class Feed {
    private let makePort: () throws -> any ObservationPort
    private var port: (any ObservationPort)?
    package private(set) var desk: Desktop
    package internal(set) var health = Health()
    package private(set) var completions: UInt64 = 0
    private var attaching: Tick?
    private var retry: Tick?
    private var nextStart: Tick = 0
    private var failures = 0
    private var requested = true
    private var dirty = false
    private var slow = false
    private var needsEpoch = false
    private var following = false
    private var lastObservation: Tick?

    package init(policy: DesktopPolicy, makePort: @escaping () throws -> any ObservationPort) {
        self.makePort = makePort
        desk = Desktop(
            policy: policy, session: SessionID(UUID().uuidString.lowercased()),
            provider: SourceID("AeroSpace"))
        health.link = .connecting
    }
    package var descriptor: Int32? { port?.descriptor }
    package var deadline: Tick? {
        var due = desk.nextExpiry
        func include(_ at: Tick) { due = min(due ?? at, at) }
        if let attaching {
            include(attaching)
        } else if let pending = desk.pending {
            include(pending.started + (slow ? 1_500 : 300) * ms)
        } else if let retry {
            include(retry)
        } else if requested {
            include(nextStart)
        }
        return due
    }
    package func stop() {
        port?.stop()
        port = nil
    }

    // All concurrent readers join the same attempt. New hints can demand exactly one
    // trailing read. A TTL alone ages the data in place and never triggers a process.
    package func demandIfDue(at now: Tick) {
        // Partial by design is not a polling trigger. Limit cache demand to focus TTL.
        if let last = lastObservation, !dirty, now >= last,
            now - last < desk.desired.limits[.focus]!
        {
            return
        }
        demand()
    }
    package func demand() {
        if requested || desk.pending != nil || attaching != nil {
            health.coalesced += 1
        } else {
            requested = true
        }
    }
    private func fail(_ reason: Reason, at now: Tick, recorded: Bool = false) {
        let connecting = attaching != nil
        attaching = nil
        if !recorded, let job = desk.pending ?? newPending(at: now) {
            _ = desk.finish(job.stamp, with: Observation(failure: reason), at: now)
            health.lastRefreshNs = now - job.started
        }
        desk.invalidate(at: now, reason: reason)
        health.sourceGaps += 1
        health.lastFailure = reason
        health.link = .disconnected
        health.queuedFollowUp = false
        needsEpoch = true
        following = false
        dirty = false
        requested = false
        completions += 1
        failures += 1
        let delays: [Tick] = [400 * ms, sec, 3 * sec]
        // Backoff belongs to scheduling. Only concrete timestamps enter the reducer.
        nextStart =
            now + (failures <= delays.count ? delays[failures - 1] : sec)
            + Tick.random(in: 0...80) * ms
        retry = failures <= delays.count ? nextStart : nil
        health.circuitOpen = retry == nil
        health.retryAtNs = retry
        if !connecting { Trace.point("SourceGap", revision: desk.revision) }
        stop()
    }
    private func newPending(at now: Tick) -> Pending? {
        desk.begin(at: now)
        return desk.pending
    }

    package func advance(at now: Tick) {
        desk.expire(at: now)
        if let attaching {
            if now >= attaching { fail(.timeout, at: now) }
            return
        }
        if let job = desk.pending {
            if now >= job.started + 1_500 * ms {
                fail(.timeout, at: now)
            } else if !slow && now >= job.started + 300 * ms {
                slow = true
                health.slowReads += 1
                desk.markSlow(at: now)
            }
            return
        }
        guard now >= nextStart, requested || retry != nil else { return }
        retry = nil
        health.retryAtNs = nil
        health.circuitOpen = false
        do {
            if port == nil {
                attaching = now + 1_200 * ms
                health.attempts += 1
                health.link = .connecting
                port = try makePort()
                try port?.subscribe()
                return
            }
            guard let job = desk.begin(at: now) else { throw Reason.busy }
            slow = false
            dirty = false
            requested = false
            health.queuedFollowUp = false
            health.maxInFlight = 1
            if following { health.followUps += 1 }
            following = false
            health.refreshes += 1
            nextStart = now + 250 * ms
            Trace.point("DispatchRead", sequence: job.sequence)
            try port?.request()
        } catch { fail(error as? Reason ?? .providerExit, at: now) }
    }

    package func receive(clock: any ObservationClock, observing: Bool) {
        guard let port else { return }
        do {
            let batch = try port.receive()
            guard batch.count <= 128 else { throw Reason.outputLimit }
            for event in batch {
                let now = clock.now()
                switch event {
                case .connected:
                    guard attaching != nil else { throw Reason.protocolError }
                    if needsEpoch {
                        desk.reconnect(at: now)
                        needsEpoch = false
                    }
                    attaching = nil
                    health.link = .hintsOnly
                    requested = true
                case .invalidated:
                    guard attaching == nil else { throw Reason.protocolError }
                    health.hints += 1
                    if dirty {
                        health.coalesced += 1
                    } else {
                        dirty = true
                        desk.invalidate(at: now)
                    }
                    if desk.pending != nil {
                        requested = true
                        following = true
                        health.queuedFollowUp = true
                    } else if observing {
                        requested = true
                    }
                case .lost(let reason):
                    fail(reason, at: now)
                    return
                case .observation(let observation, let cost):
                    guard let job = desk.pending else { throw Reason.outOfOrder }
                    guard now < job.started + 1_500 * ms else { throw Reason.timeout }
                    Trace.point("ProviderReturn", sequence: job.stamp.sequence)
                    let rejected = Trace.stage("Commit") {
                        desk.finish(job.stamp, with: observation, at: now)
                    }
                    if let rejected { throw rejected }
                    Trace.point("Published", sequence: job.stamp.sequence, revision: desk.revision)
                    health.cost = cost
                    health.lastRefreshNs = now - job.started
                    lastObservation = now
                    health.lastFailure = desk.latestFailure
                    if observation.version.value == nil {
                        fail(health.lastFailure ?? .unavailable, at: now, recorded: true)
                        return
                    }
                    failures = 0
                    completions += 1
                }
            }
        } catch { fail(error as? Reason ?? .providerExit, at: clock.now()) }
    }
}
