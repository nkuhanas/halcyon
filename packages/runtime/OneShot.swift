import Darwin
import DesktopCore
import Foundation
import LocalSystem

package enum OneShot {
    package static func run(
        _ request: Request, policy: DesktopPolicy, makePort: () throws -> any ObservationPort
    ) throws -> Reply {
        try request.validate()
        guard request.action != .watch else { throw Reason.noSession }
        var desk = Desktop(
            policy: policy, session: SessionID(UUID().uuidString.lowercased()),
            provider: SourceID("AeroSpace"))
        var health = Health()
        var queue = Admission()
        guard let ticket = queue.offer(PrincipalID("local"), at: monotonic()), queue.take() == ticket
        else { throw Reason.busy }
        health.operations = queue.totals
        defer {
            queue.finish(ticket)
            queue.release(ticket, delivered: true)
        }
        if request.action == .capabilities {
            return Registry.answer(request, desktop: desk, health: health, origin: .local, at: monotonic())
        }
        let start = monotonic()
        let deadline = start + 1_500 * ms
        guard let reading = desk.begin(at: start) else { throw Reason.busy }
        let result: Observation
        do {
            let source = try makePort()
            defer { source.stop() }
            guard monotonic() < deadline else { throw Reason.timeout }
            try source.request()
            var receipt: Observation?
            // A passive worker may signal a change during collection. Consume its
            // matching receipt on this same deadline, even across poll turns.
            var invalidated = false
            var items = [watches(source.descriptor)]
            while true {
                guard monotonic() < deadline, try waitFor(&items, until: deadline) > 0 else {
                    throw Reason.timeout
                }
                let batch = try source.receive()
                guard monotonic() < deadline else { throw Reason.timeout }
                guard batch.count <= 128 else { throw Reason.outputLimit }
                for input in batch {
                    guard receipt == nil else { throw Reason.protocolError }
                    switch input {
                    case .invalidated:
                        invalidated = true
                        health.hints += 1
                    case .observation(let v, let cost):
                        receipt = invalidated ? Observation(failure: .invalidated) : v
                        health.cost = cost
                    case .lost(let reason): throw reason
                    case .connected: throw Reason.protocolError
                    }
                }
                if let receipt {
                    result = receipt
                    break
                }
            }
        } catch {
            result = Observation(failure: (error as? Reason) ?? .providerExit)
        }
        let now = monotonic()
        _ = desk.finish(reading, with: result, at: now)
        health.refreshes = 1
        health.maxInFlight = 1
        health.attempts = 1
        health.lastRefreshNs = now - start
        health.lastFailure = desk.latestFailure
        if request.action == .health { health.responder = ProcessUsage.sample() }
        return Registry.answer(request, desktop: desk, health: health, origin: .finite, at: now)
    }
}
