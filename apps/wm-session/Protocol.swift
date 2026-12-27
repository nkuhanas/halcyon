import BarSession
import Darwin
import Foundation

// Only the installed login guardian issues a commission. It holds until
// either process stops or the guardian requests a stop.
package struct Commission: Codable, Sendable {
    package let session: String
    package let profileRevision: String?
    /// The previous worker stopped halfway through its own move.
    package let finish: Bool?

    package init(_ session: String, profileRevision: String? = nil, finish: Bool = false) {
        self.session = session
        self.profileRevision = profileRevision
        self.finish = finish
    }
}

package enum Direction: Codable, Sendable {
    case prepare(Commission)
    case begin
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
    /// Why the stream in front was last not picked up. Nil once it has a workspace and the focus.
    /// `unfocused`: it has a workspace, but no window the WM placed reports the focus.
    package enum StreamWait: String, Sendable, Codable {
        case launch, occupied, unmatched, unfocused
    }
    package var stream: StreamWait?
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
/// One owner command, for diagnosis. Routes and outcomes are fixed vocabulary; windows are
/// WindowServer numbers and processes are ids. Never a title, bundle or argument.
package struct CommandTrace: Codable, Sendable, Equatable {
    package let at: Int64
    package let route: String
    /// Picked in the launcher (D56).
    package let chosen: Bool
    package let outcome: String
    /// Activation generations when stamped and when dispatched. A difference vetoes key requests.
    package let stamped, dispatched: UInt64
    package let focusedBefore, focusedAfter: UInt64?
    package let frontmost: Int32?
}

/// Where the WM believes each managed window is, by number. Join with `status --json`'s stack.
package struct DeskTrace: Codable, Sendable, Equatable {
    package struct Window: Codable, Sendable, Equatable {
        package let window: UInt64
        package let pid: UInt64
        package let slot: Int?
        package let floating, visible: Bool
        package init(window: UInt64, pid: UInt64, slot: Int?, floating: Bool, visible: Bool) {
            (self.window, self.pid, self.slot, self.floating, self.visible) = (window, pid, slot, floating, visible)
        }
    }
    package let selected: Int
    /// The workspace each display shows.
    package let shown: [Int]
    package let focus: UInt64?
    package let windows: [Window]

    package init(selected: Int, shown: [Int], focus: UInt64?, windows: [Window]) {
        (self.selected, self.shown, self.focus, self.windows) = (selected, shown, focus, windows)
    }
}

/// A managed window the WM stopped managing. `onScreen` means the WindowServer still showed it.
package struct DepartureTrace: Codable, Sendable, Equatable {
    package let at: Int64
    package let window, pid: UInt64
    package let hidden, onScreen: Bool
}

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
    /// The processes owning held windows, so status can name the apps.
    package let held: [HeldTrace]?
    package let refusals: Refusals?
    package let floating: FloatingOrder.Counts?
    package let outline: OutlineHealth?
    package private(set) var trail: [CommandTrace]?
    package private(set) var desk: DeskTrace?
    package private(set) var departed: [DepartureTrace]?
    /// Retired while still on screen: the window is left unmanaged until it closes.
    package let releasedLive: Int?

    package init(writes: Int, frames: Int, visibleSplits: Int = 0, input: OwnerCosts? = nil, stream: Bool = false,
                 interrupted: Bool = false, failure: TrialError? = nil,
                 launches: LaunchCounts = LaunchCounts(), endedBy: EndReason = .timer,
                 tiling: TilingCosts? = nil, hover: HoverCosts.Summary? = nil, navigation: OwnerInbox.Counts? = nil,
                 recovery: Transactions.Recovery? = nil, floating: FloatingOrder.Counts? = nil,
                 closes: CloseWatch.Counts? = nil, refusals: Refusals? = nil,
                 outline: OutlineHealth? = nil, unmatched: Int? = nil, checkpointFailed: Bool? = nil, heldArrivals: Int? = nil,
                 held: [HeldTrace]? = nil, trail: [CommandTrace]? = nil, desk: DeskTrace? = nil, departed: [DepartureTrace]? = nil,
                 releasedLive: Int? = nil) {
        self.departed = departed
        self.releasedLive = releasedLive
        self.trail = trail
        self.desk = desk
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
        self.held = held
    }

    /// Drops the least useful trace: the oldest command, then the oldest departure, then the whole desk.
    mutating func trim() -> Bool {
        if trail?.isEmpty == false { trail?.removeFirst() }
        else if departed?.isEmpty == false { departed?.removeFirst() }
        else if desk != nil { desk = nil }
        else { return false }
        return true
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
    case ready(screens: Int)
    case active
    case beat
    case sample(WriterReceipt)
    case finished(WriterReceipt)
    case failed(TrialError)
}

package enum Wire {
    package static func encode<Value: Encodable>(_ message: Value) throws -> Data {
        var data = try JSONEncoder().encode(message)
        guard data.count <= 4095 else { throw TrialError.channel }
        data.append(10)
        return data
    }

    /// Traces yield to the packet limit. A dropped sample would leave an old status looking current.
    package static func encode(sample receipt: WriterReceipt, as kind: (WriterReceipt) -> Progress = Progress.sample) throws -> Data {
        var receipt = receipt
        while true {
            do { return try encode(kind(receipt)) }
            catch { guard receipt.trim() else { throw error } }
        }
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
