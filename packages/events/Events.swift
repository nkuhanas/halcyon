import Darwin
import Dispatch
import Foundation
import Synchronization
import notify

/// Payload-free, per-user invalidations. These are hints, including when
/// sent by another same-user app. They never encode a control or an identity.
package struct EventSignal: Sendable {
    package enum Topic: String, Sendable {
        case activity, appearance, captureSurface, pointerPreferences, pointerStatus
        case keyPreferences, keyStatus, inputOwnership
        case machineStatus, clipboardStatus, clipStatus
    }
    private let name: String

    package init(_ topic: Topic, isolated: UUID? = nil) {
        name = "user.uid.\(getuid()).io.halcyon.\(topic.rawValue).v1." + (isolated?.uuidString ?? "local")
    }

    @discardableResult package func publish() -> Bool { notify_post(name) == NOTIFY_STATUS_OK }

    @MainActor
    package func observe(_ invalidate: @escaping @MainActor @Sendable () -> Void) -> EventToken? {
        subscribe(on: .main) { MainActor.assumeIsolated { invalidate() } }
    }

    package func subscribe(on queue: DispatchQueue, _ receive: @escaping @Sendable () -> Void) -> EventToken? {
        let subscription = EventToken()
        let success = subscription.attach(name: name, queue: queue, receive: receive)
        return success ? subscription : nil
    }
}

package final class EventToken: Sendable {
    private let token = Mutex<Int32?>(nil)

    fileprivate init() {}
    fileprivate func attach(name: String, queue: DispatchQueue, receive: @escaping @Sendable () -> Void) -> Bool {
        token.withLock { registered in
            var next: Int32 = 0
            guard notify_register_dispatch(name, &next, queue, { [weak self] delivered in
                guard self?.token.withLock({ $0 == delivered }) == true else { return }
                receive()
            }) == NOTIFY_STATUS_OK else { return false }
            registered = next
            return true
        }
    }

    package func cancel() {
        let active = token.withLock { value in
            defer { value = nil }
            return value
        }
        if let active { notify_cancel(active) }
    }

    deinit { cancel() }
}

/// One subscribed source can have many local UI consumers. One bounded read
/// off the main actor plus one dirty bit. A closed or replaced session cannot
/// deliver its result, even if synchronous I/O completes after cancellation.
@MainActor
package final class EventFeed<Cursor: Sendable, Update: Sendable> {
    package typealias Resolver = @Sendable (Cursor?) throws -> (Cursor, Update)
    package typealias Receiver = @MainActor (Result<Update, any Error>) -> Void
    private let signal: EventSignal
    private let resolve: Resolver
    private var token: EventToken?
    private var cursor: Cursor?
    private var receive: Receiver?
    private var pending = false
    private var work: Task<Void, Never>?
    private var generation: UInt64 = 0
    private var retries = 0
    private var nextRead: ContinuousClock.Instant?

    package init(_ signal: EventSignal, resolve: @escaping Resolver) {
        self.signal = signal
        self.resolve = resolve
    }

    @discardableResult package func start(receive: @escaping Receiver) -> Bool {
        stop()
        let active = generation
        self.receive = receive
        token = signal.observe { [weak self] in
            guard let self, self.generation == active else { return }
            self.refresh()
        }
        // Subscribe before seeding. Even registration failure gets a readable seed.
        refresh()
        return token != nil
    }

    package func refresh() {
        guard receive != nil else { return }
        guard work == nil else { pending = true; return }
        let (active, cursor, resolve) = (generation, cursor, resolve)
        // Start promptly after idle and limit consecutive read starts. The
        // resolver's own time counts toward the spacing between two reads.
        let now = ContinuousClock.now
        let earliest = retries > 0 ? now + .milliseconds(75 * retries) : (nextRead ?? now)
        work = Task { [weak self] in
            if earliest > now {
                do { try await Task.sleep(until: earliest, tolerance: .milliseconds(1), clock: .continuous) }
                catch { return }
            }
            guard !Task.isCancelled, self?.generation == active else { return }
            self?.nextRead = ContinuousClock.now + .milliseconds(15)
            let result = await Task.detached(priority: .utility) { Result { try resolve(cursor) } }.value
            guard let self, !Task.isCancelled, self.generation == active else { return }
            let update: Result<Update, any Error>
            switch result {
            case .success(let (next, value)):
                self.cursor = next
                self.retries = 0
                update = .success(value)
            case .failure(let error):
                if self.retries < 2 { self.retries += 1; self.pending = true }
                update = .failure(error)
            }
            let again = self.pending
            self.work = nil
            self.pending = false
            self.receive?(update)
            if again && self.generation == active { self.refresh() }
        }
    }

    package func stop() {
        generation &+= 1
        token?.cancel()
        token = nil
        work?.cancel()
        work = nil
        pending = false
        cursor = nil
        nextRead = nil
        retries = 0
        receive = nil
    }
}
