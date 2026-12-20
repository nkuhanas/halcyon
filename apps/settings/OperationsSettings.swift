import Foundation
import Operations
import Scopes
import SettingsUI

/// Talks to this machine's halcyond. Every call runs off the main thread with a short timeout;
/// a failure keeps the last reading visible and marks it stale.
@MainActor final class OperationsSettings {
    private let model: OperationsModel
    private let socket: URL?
    private var generation: UInt64 = 0

    init(_ model: OperationsModel, home: URL) {
        self.model = model
        socket = (try? ScopeMachine.load(home: home, hostname: ScopeMachine.localHostname)).map { Wire.socket($0.settings) }
    }

    func start() {
        model.send = { [weak self] action in
            switch action {
            case .refresh: self?.refresh()
            case .answer(let id, let answer): self?.answer(id, answer)
            }
        }
    }

    func refresh() {
        guard let socket else { model.snapshot = nil; return }
        generation &+= 1
        let token = generation
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { Result { try Self.read(socket) } }.value
            guard let self, generation == token else { return }
            switch result {
            case .success(let snapshot):
                model.snapshot = snapshot
                model.stale = false
            case .failure:
                model.stale = model.snapshot != nil
            }
        }
    }

    private func answer(_ id: String, _ answer: String) {
        guard let socket, !model.busy else { return }
        model.busy = true
        model.message = nil
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { try WireClient(socket: socket, timeout: 3).call("escalation.answer", ["id": id, "answer": answer])["receipt"] as? String }
            }.value
            guard let self else { return }
            model.busy = false
            switch result {
            case .success(let receipt) where receipt == "verified": break
            case .success(let receipt): model.message = "halcyond answered \(receipt ?? "nothing"). Check the current state."
            case .failure(let error): model.message = "Couldn’t answer: \(error)"
            }
            refresh()
        }
    }

    private nonisolated static func read(_ socket: URL) throws -> OperationsSnapshot {
        let client = try WireClient(socket: socket, timeout: 3)
        return OperationsSnapshot.parse(status: try client.call("status"), capacity: try client.call("capacity.show"),
                                        escalations: try client.call("escalations.list"), sessions: try client.call("sessions.list"),
                                        delegations: try client.call("delegations.list"), jobs: try client.call("jobs.list"),
                                        now: Date().timeIntervalSince1970)
    }
}
