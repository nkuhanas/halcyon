import BarSession
import Darwin
import Foundation

package enum TrialKind: String, Codable, Sendable { case proof, desktop }

package struct Commission: Codable, Sendable {
    package let kind: TrialKind
    package let session: String
    package let seconds: Int
    package let fixture: pid_t?
    package let resident: Bool
    package let independent: Bool
    package let profileRevision: String?

    // A resident commission is issued only by the installed login guardian.
    // Timed requests, including a malformed zero, can never turn into one.
    package init(_ kind: TrialKind, _ session: String, seconds: Int, fixture: pid_t?,
                 resident: Bool = false, independent: Bool = false, profileRevision: String? = nil) {
        self.kind = kind
        self.session = session
        self.seconds = seconds
        self.fixture = fixture
        self.resident = resident
        self.independent = independent
        self.profileRevision = profileRevision
    }

    package static let running = UInt64.max - 60 * Clock.second
    package var valid: Bool {
        if resident { return kind == .desktop && seconds == 0 && fixture == nil }
        return !independent && (1...300).contains(seconds)
    }

    package func accepts(_ end: UInt64, now: UInt64) -> Bool {
        guard valid, now < end else { return false }
        return resident ? end == Self.running : end - now <= UInt64(seconds) * Clock.second
    }
}

package enum Direction: Codable, Sendable {
    case prepare(Commission)
    case begin(until: UInt64)
    case stop
}

package struct LaunchCounts: Codable, Sendable, Equatable {
    package enum Waiting: String, Sendable, Codable {
        case process, surface, accessibleWindow, stableFrame, placement
    }
    package var awaiting: Waiting?
    package var discovery: DiscoveryCosts.Summary?
    package var input: OwnerInbox.LaunchInput?
    package enum Withheld: String, Sendable, Codable {
        case previousLaunch, destination, focus, expired, superseded, stream, unavailable, closing
    }
    package var lastWithheld: Withheld?
    package var withheld: Int?
    package var requested = 0
    package var started = 0
    package var placed = 0
    package init() {}
}

package enum EndReason: String, Codable, Sendable {
    case button, timer, supervisor, interrupted, proof, failure
}

// Keep verified work even when the last transaction or return fails.
// The guardian still rejects the receipt on ANY unresolved effect.
package struct WriterReceipt: Codable, Sendable, Equatable {
    package let writes, frames, visibleSplits: Int
    package let input: OwnerCosts?
    package let stream, interrupted: Bool
    package let failure: TrialError?
    package let launches: LaunchCounts
    package let endedBy: EndReason
    package let tiling: TilingCosts?
    package let hover: HoverCosts.Summary?
    package let navigation: OwnerInbox.Counts?
    package let recovery: Transactions.Recovery?
    package let closes: CloseWatch.Counts?
    package let unmatched: Int?
    package let checkpointFailed: Bool?
    package let heldArrivals: Int?
    package let refusals: Refusals?
    package let floating: FloatingOrder.Counts?
    package let outline: OutlineHealth?

    package init(writes: Int, frames: Int, visibleSplits: Int = 0, input: OwnerCosts? = nil, stream: Bool = false,
                 interrupted: Bool = false, failure: TrialError? = nil,
                 launches: LaunchCounts = LaunchCounts(), endedBy: EndReason = .timer,
                 tiling: TilingCosts? = nil, hover: HoverCosts.Summary? = nil, navigation: OwnerInbox.Counts? = nil,
                 recovery: Transactions.Recovery? = nil, floating: FloatingOrder.Counts? = nil,
                 closes: CloseWatch.Counts? = nil, refusals: Refusals? = nil,
                 outline: OutlineHealth? = nil, unmatched: Int? = nil, checkpointFailed: Bool? = nil, heldArrivals: Int? = nil) {
        self.writes = writes
        self.frames = frames
        self.visibleSplits = visibleSplits
        self.input = input
        self.stream = stream
        self.interrupted = interrupted
        self.failure = failure
        self.launches = launches
        self.endedBy = endedBy
        self.tiling = tiling
        self.hover = hover
        self.navigation = navigation
        self.recovery = recovery
        self.floating = floating
        self.outline = outline
        self.closes = closes
        self.refusals = refusals
        self.unmatched = unmatched
        self.checkpointFailed = checkpointFailed
        self.heldArrivals = heldArrivals
    }

    package var issue: TrialError? {
        if let failure { return failure }
        if interrupted { return .interruptedLayout }
        guard writes >= 0, frames > 0, (0...frames).contains(visibleSplits) else { return .unverified }
        return nil
    }
}

// Fixed enums and aggregate counters are the *only* output of the writer.
// Never print third-party messages or identifiers from an IPC channel.
package enum Progress: Codable, Sendable, Equatable {
    case ready(screens: Int, joined: Int)
    case active(shortcuts: Int)
    case beat
    case sample(WriterReceipt)
    case verified(ProofStep, changed: Int, microseconds: UInt64)
    case finished(WriterReceipt)
    case failed(TrialError)
}

package enum ProofStep: String, Codable, CaseIterable, Sendable {
    case tile, split, swap, solo, restore, send, reveal, back, reunite, full, unmask, float, retile
}

package enum Wire {
    package static func encode<Value: Encodable>(_ message: Value) throws -> Data {
        var data = try JSONEncoder().encode(message)
        guard data.count <= 4095 else { throw TrialError.channel }
        data.append(10)
        return data
    }

    package static func report(_ value: Progress) throws {
        try Channel.send(encode(value), to: STDOUT_FILENO)
    }

    // Only two non-overlapping request/reply turns precede the active
    // interval. Once active, any input, hangup or error revokes the writer.
    package static func next(until deadline: UInt64) throws -> Direction {
        var packet = Data()
        var page = [UInt8](repeating: 0, count: 4096)
        while packet.count < 4096 && Clock.now < deadline {
            if try !Channel.available(STDIN_FILENO, milliseconds: Clock.wait(deadline)) { continue }
            let n = recv(STDIN_FILENO, &page, page.count, MSG_DONTWAIT)
            if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            guard n > 0 else { throw TrialError.channel }
            packet.append(contentsOf: page.prefix(n))
            if let end = packet.firstIndex(of: 10) {
                guard end + 1 == packet.count, packet.count <= 4096 else { throw TrialError.channel }
                return try JSONDecoder().decode(Direction.self, from: packet[..<end])
            }
        }
        throw TrialError.timeout
    }

    static var stopped: Bool {
        var item = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        return poll(&item, 1, 0) != 0
    }
}
