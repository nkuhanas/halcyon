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
            try source.request()
            var receipt: Observation?
            var items = [watches(source.descriptor)]
            while receipt == nil {
                guard monotonic() < deadline, try waitFor(&items, until: deadline) > 0 else {
                    throw Reason.timeout
                }
                for input in try source.receive() {
                    switch input {
                    case .observation(let v, let cost):
                        receipt = v
                        health.cost = cost
                    case .lost(let reason): throw reason
                    default: throw Reason.protocolError
                    }
                }
            }
            result = receipt!
        } catch {
            result = Observation(failure: (error as? Reason) ?? .providerExit)
        }
        let now = monotonic()
        _ = desk.finish(reading, with: result, at: now)
        health.refreshes = 1
        health.maxInFlight = 1
        health.attempts = 1
        health.lastRefreshNs = now - start
        health.lastFailure = desk.journal.last?.reason
        if request.action == .health { health.responder = ProcessUsage.sample() }
        return Registry.answer(request, desktop: desk, health: health, origin: .finite, at: now)
    }
}
