import Delegation

// A view of exactly what this client can inspect. No cursors, channel
// witnesses, operation IDs, payloads or owner audit records leave the session.
package struct AgentInspection: Equatable, Sendable {
    package struct Model: Equatable, Sendable {
        package let window, revision: UInt64
    }

    package let sequence: UInt64
    package let reseeded: Bool
    package let models: [Model]
    package let latestStatus: String?
    package let awaitingReadback: Bool
}

extension DesktopSession {
    // UI and IPC are separate hosts. Only an explicit view of the simulated
    // client subscribes here. Rendering and reading scene never open a stream.
    package mutating func inspectAgent() -> AgentInspection? {
        guard let lease, broker.active(lease), let grant, grant == (try? currentScope(allowPending: true))
        else { return nil }
        var reseeded = false
        if let cursor = inspectionCursor {
            switch broker.replay(lease, after: cursor) {
            case .denied: return nil
            case .gap:
                inspectionCursor = nil
                reseeded = true
            case .changes(let changes):
                if let next = changes.last { inspectionCursor = next.cursor }
            }
        }
        if inspectionCursor == nil { inspectionCursor = broker.subscribe(lease)?.cursor }
        guard let cursor = inspectionCursor, let visible = broker.projection(lease) else { return nil }
        let last = broker.latestOperation(lease).flatMap { broker.lookup(lease, id: $0) }
        return AgentInspection(
            sequence: cursor.sequence, reseeded: reseeded,
            models: visible.rows.map { .init(window: $0.target.id.generation, revision: $0.modelRevision) },
            latestStatus: last?.status.rawValue, awaitingReadback: delayedLayout != nil)
    }
}
