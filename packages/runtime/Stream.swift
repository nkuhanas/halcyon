import DesktopCore
import LocalSystem

// A single conflated slot per subscriber. Never retain a copy of desktop state per revision.
// A notice advances the journal cursor, not the consumer's state snapshot.
// Replay short bursts in order. Gap and end frames cannot acknowledge unseen data.
package struct Stream {
    package static let replayLimit: UInt64 = 4
    package static let frameLimit = 64 * 1024
    package let until: Tick
    private var remaining: Int
    package private(set) var cursor: UInt64?
    private var needsGap = false
    private var needsSeed = false
    package init(_ request: Request, session: SessionID, at now: Tick) {
        until = now + Tick(request.seconds ?? 30) * sec
        remaining = request.limit ?? 20
        guard let after = request.after else { return }
        let bits = after.split(separator: "/")
        if bits.count == 2, bits[0] == session.rawValue, let last = UInt64(bits[1]) {
            cursor = last
        } else {
            needsGap = true
        }
    }
    package func due(_ revision: UInt64, at now: Tick) -> Bool {
        needsGap || needsSeed || remaining == 0 || now >= until || cursor != revision
    }
    package mutating func next(_ revision: UInt64, at now: Tick) -> Reply.Event? {
        guard due(revision, at: now) else { return nil }
        if !needsSeed && (remaining == 0 || now >= until) { return .end }
        if needsGap || (cursor.map { $0 > revision || revision - $0 > Self.replayLimit } ?? false) {
            needsGap = false
            cursor = nil
            needsSeed = true
            return .gap
        }
        let type: Reply.Event = cursor == nil ? .seed : .change
        cursor = cursor.map { $0 + 1 } ?? revision
        remaining -= 1
        needsSeed = false
        return type
    }
}
