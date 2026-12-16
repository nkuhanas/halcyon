import CryptoKit
import Foundation
import HalcyonEvents
import OSLog
import Synchronization

/// UI and supervisor threads enqueue typed values only. One utility lane
/// drains all pending items in one transaction, with no timer when idle.
package final class ActivitySession: Sendable {
    package typealias Sink = @Sendable ([ActivityRow]) throws -> Void
    private static let capacity = 64
    private static let reserve = 8
    private struct State {
        var items = [ActivityItem]()
        var lost = 0
        var running = false
        var build: String?
        var unhealthy = false
    }
    private let state = Mutex(State())
    private let queue = DispatchQueue(label: "io.halcyon.activity", qos: .utility)
    private let group = DispatchGroup()
    private let app: Product
    package let session: String
    private let sink: Sink

    package init(_ app: Product, session: String = ActivityItem.sessionID,
                 sink: @escaping Sink = {
                     try Journal.local.append($0)
                     EventSignal(.activity).publish()
                 }) {
        self.app = app
        self.session = ActivityItem.validID(session) ? session : ActivityItem.sessionID
        self.sink = sink
    }

    package func record(_ level: Severity, _ event: ActivityEvent, _ reason: Cause = .none, count: Int = 1) {
        guard count > 0 else { return }
        let item = ActivityItem(app, session: session, level, event, reason, count: min(count, Int(Int32.max)))
        let launch = state.withLock { buffer -> Bool in
            let important = level == .error || level == .crash
            if buffer.items.count >= (important ? Self.capacity : Self.capacity - Self.reserve) {
                buffer.lost = min(buffer.lost + 1, Int(Int32.max))
                if important, let index = buffer.items.firstIndex(where: { $0.level == .info || $0.level == .warning }) {
                    buffer.items.remove(at: index)
                } else { return false }
            }
            buffer.items.append(item)
            if buffer.running { return false }
            buffer.running = true
            group.enter()
            return true
        }
        if launch { queue.async { self.drain() } }
    }

    private func drain() {
        defer { group.leave() }
        let build = state.withLock { $0.build } ?? Self.buildID()
        state.withLock { $0.build = build }
        while true {
            let items = state.withLock { buffer -> [ActivityItem] in
                guard !buffer.items.isEmpty else { buffer.running = false; return [] }
                var batch = buffer.items
                buffer.items = []
                if buffer.lost > 0 {
                    batch.append(ActivityItem(app, session: session, .warning, .dropped,
                                              buffer.unhealthy ? .storage : .overflow, count: buffer.lost))
                    buffer.lost = 0
                }
                return batch
            }
            guard !items.isEmpty else { return }
            let rows = items.map { ActivityRow(build: build, item: $0) }
            do {
                try sink(rows)
                state.withLock { $0.unhealthy = false }
            } catch {
                // No hot retry loop. Surface one local warning per outage and
                // report the discontinuity on the next successful transaction.
                let first = state.withLock { buffer in
                    for item in items {
                        buffer.lost = min(buffer.lost + (item.event == .dropped ? item.count : 1), Int(Int32.max))
                    }
                    defer { buffer.unhealthy = true }
                    return !buffer.unhealthy
                }
                if first {
                    Logger(subsystem: "io.halcyon", category: "activity").error("Local event storage unavailable")
                }
            }
        }
    }

    private static func buildID() -> String {
        guard let url = Bundle.main.executableURL, let bytes = try? Data(contentsOf: url, options: .mappedIfSafe)
        else { return "000000000000" }
        return SHA256.hash(data: bytes).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    /// For shutdown and isolated qualification only. Never wait on a desktop action.
    @discardableResult package func drainBeforeExit(milliseconds: Int = 220) -> Bool {
        group.wait(timeout: .now() + .milliseconds(milliseconds)) == .success
    }
}

package enum Activity {
    private static let current = Mutex<ActivitySession?>(nil)

    package static func start(_ app: Product, session: String = ActivityItem.sessionID) {
        let log = ActivitySession(app, session: session)
        let fresh = current.withLock { installed -> Bool in
            if installed != nil { return false }
            installed = log
            return true
        }
        if fresh {
            log.record(.info, .started)
            // Covers NSApplication.terminate and ordinary exit. Crashes must
            // be observed externally, never by doing database work in a signal.
            atexit { Activity.finish() }
        }
    }

    package static func record(_ level: Severity, _ event: ActivityEvent, _ reason: Cause = .none, count: Int = 1) {
        current.withLock { $0 }?.record(level, event, reason, count: count)
    }

    package static func finish() {
        let log = current.withLock { item in
            defer { item = nil }
            return item
        }
        log?.record(.info, .stopped)
        log?.drainBeforeExit()
    }
}
