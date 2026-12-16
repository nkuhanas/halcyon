import Foundation

/// One non-overlapping presentation slot. Values can only affect this lane.
/// Hosts perform any domain action separately and revalidate its authority.
/// Use injected instants for replay. Deadlines keep advancing while occluded.
package struct PresentationLane<Key: Hashable & Sendable, Content: Equatable & Sendable>: Sendable {
    package typealias Instant = ContinuousClock.Instant

    package struct Ticket: Equatable, Sendable {
        fileprivate let host: UUID
        fileprivate let number: UInt64
    }

    package struct Visible: Equatable, Sendable {
        package let ticket: Ticket
        package let key: Key
        package let content: Content
        package let until: Instant
    }

    package enum Admission: Equatable, Sendable {
        case accepted(Ticket), replaced(Ticket), expired, full
    }

    private struct Request: Sendable {
        let key: Key
        let ticket: Ticket
        let content: Content
        let earliest, expires: Instant
        let duration: Duration
    }

    private let host: UUID
    private let capacity: Int
    private var sequence: UInt64 = 0
    private var waiting = [Request]()
    package private(set) var visible: Visible?

    package init(capacity: Int, host: UUID = UUID()) {
        precondition((1...64).contains(capacity))
        self.capacity = capacity
        self.host = host
    }

    package var count: Int { waiting.count + (visible == nil ? 0 : 1) }

    /// A host schedules one wake only for a change in visible state. No frame loop.
    package var nextChange: Instant? {
        visible?.until ?? waiting.lazy.map(\.earliest).min()
    }

    @discardableResult
    package mutating func submit(_ content: Content, key: Key, now: Instant, after grace: Duration = .zero,
                                 duration: Duration, expires: Instant) -> Admission {
        advance(to: now)
        let earliest = now.advanced(by: max(.zero, grace))
        guard expires > earliest, duration > .zero else { return .expired }
        let index = waiting.firstIndex { $0.key == key }
        let current = visible?.key == key
        guard current || index != nil || count < capacity else { return .full }
        sequence += 1
        let ticket = Ticket(host: host, number: sequence)
        // A flood of identical notices must never extend a visible deadline
        // or postpone a pending notice indefinitely. Supersede its old ticket.
        if current, let old = visible {
            visible = Visible(ticket: ticket, key: key, content: content, until: min(old.until, expires))
        } else {
            let ready = index.map { min(waiting[$0].earliest, earliest) } ?? earliest
            let request = Request(key: key, ticket: ticket, content: content, earliest: ready,
                                  expires: expires, duration: duration)
            if let index { waiting[index] = request }
            else { waiting.append(request) }
            advance(to: now)
        }
        return current || index != nil ? .replaced(ticket) : .accepted(ticket)
    }

    package mutating func advance(to now: Instant) {
        if let visible, now >= visible.until { self.visible = nil }
        waiting.removeAll { now >= $0.expires }
        guard visible == nil, let index = waiting.firstIndex(where: { $0.earliest <= now }) else { return }
        let next = waiting.remove(at: index)
        visible = Visible(ticket: next.ticket, key: next.key, content: next.content,
                          until: min(next.expires, now.advanced(by: next.duration)))
    }

    /// First terminal result wins. Old releases cannot dismiss replacements.
    @discardableResult
    package mutating func finish(_ ticket: Ticket, now: Instant) -> Bool {
        advance(to: now)
        guard visible?.ticket == ticket else { return false }
        visible = nil
        advance(to: now)
        return true
    }

    package mutating func withdraw(_ key: Key, now: Instant) {
        waiting.removeAll { $0.key == key }
        if visible?.key == key { visible = nil }
        advance(to: now)
    }

    package mutating func clear() {
        visible = nil
        waiting.removeAll()
    }
}
