import DesktopCore
import Foundation
import LocalSystem

package struct Accounting: Codable, Equatable, Sendable {
    package internal(set) var offered = 0, admitted = 0, rejected = 0, completed = 0, cancelled = 0,
        unresolved = 0
    package internal(set) var peak = 0, peakQueued = 0, terminal = 0, undelivered = 0
    package init() {}
}
package struct Health: Codable, Sendable {
    package enum Link: String, Codable, Sendable { case finite, connecting, hintsOnly, disconnected }
    package internal(set) var link: Link = .finite
    package internal(set) var cost = ReadCost()
    package internal(set) var refreshes = 0, followUps = 0, coalesced = 0, hints = 0, sourceGaps = 0,
        clientGaps = 0
    package internal(set) var connections = 0, watches = 0, peakConnections = 0, refusedConnections = 0,
        rejectedPeers = 0
    package internal(set) var bufferedBytes = 0, peakBytes = 0, oldestQueuedNs: Tick = 0
    package internal(set) var lastFailure: Reason?
    package internal(set) var attempts = 0, slowReads = 0, maxInFlight = 0, queuedFollowUp = false
    package internal(set) var timedOutClients = 0, malformedClients = 0, rejectedCapacity = 0
    package internal(set) var operations = Accounting()
    package internal(set) var lastRefreshNs: Tick?
    package init() {}
}

package struct Reply: Codable, Sendable {
    package struct Screen: Codable, Sendable {
        package let id: String
        package let main, builtIn: Bool
        package let x, y, width, height: Int
    }
    package struct Assignment: Codable, Sendable {
        package let role: Bank.Role
        package let state: String
    }
    package struct Row: Codable, Sendable {
        package let id: SpaceID
        package let kind: SpaceKind
        package let display: String?
        package let visible: Bool?
        package let occupied: Int?
    }
    package struct WindowRow: Codable, Sendable {
        package let generation: UInt64
        package let workspace: SpaceID
    }
    package struct Catalog: Codable, Sendable {
        package var actions = Action.allCases.map(\.descriptor)
        package var profile = "localReader"
        package var mutation = false
        package var permissions = ["sameLogin", "matchingBuild"]
        package var completion = "typed result or explicit failure"
        package var cancellation = "disconnect ends this request"
        package var retry = "safe read, new session requires new baseline"
        package var backend = "optional for discovery, required for fresh observations"
        package var requestBytes = Wire.requestLimit
        package var replyBytes = Wire.responseLimit
    }
    package enum Origin: String, Codable, Sendable { case finite, cached, refreshed, stream, local }
    package enum Event: String, Codable, Sendable { case seed, change, gap, end }
    package let schema: Int
    package let id: String
    package let action: Action
    package let origin: Origin
    package var error: Reason?
    package var session: SessionID?
    package var revision: UInt64?
    package var epoch: UInt64?
    package var sequence: UInt64?
    package var source: SourceID?
    package var backendVersion: String?
    package var quality: Quality?
    package var refreshing: Bool?
    package var fieldStates: [FieldState]?
    package var cursor: String?
    package var event: Event?
    package var gapReason: Reason?
    package var focus: SpaceID?
    package var displays: [Screen]?
    package var banks: [Assignment]?
    package var workspaces: [Row]?
    package var windows: [WindowRow]?
    package var catalog: Catalog?
    package var health: Health?
    package var journal: [Explanation]?
    package var sampledNs: Tick?
    package var admittedNs: Tick?
    package var queuedNs: Tick?
    package var servedNs: Tick?
    package var connection: UInt64?
    package var admission: UInt64?
    package var authNs: Tick?
    package var clientNs: Tick?
    package var waitingNs: Tick?
    package var refreshNs: Tick?

    package init(_ request: Request, origin: Origin, error: Reason? = nil) {
        schema = 1
        id = request.id
        action = request.action
        self.origin = origin
        self.error = error
    }

    package func write(json: Bool) throws {
        var data = try json ? Wire.encode(self) : Data(text.utf8)
        data.append(10)
        try FileHandle.standardOutput.write(contentsOf: data)
    }
}

package enum Registry {
    package static func answer(
        _ request: Request, desktop d: Desktop, health: Health, origin: Reply.Origin,
        at now: Tick, event: Reply.Event? = nil, gap: Reason? = nil
    ) -> Reply {
        var out = Reply(request, origin: origin)
        out.session = d.session
        out.revision = d.revision
        out.cursor = "\(d.session.rawValue)/\(d.revision)"
        out.event = event
        out.gapReason = gap
        if request.action == .capabilities {
            out.catalog = Reply.Catalog()
            return out
        }
        out.quality = d.quality(at: now)
        out.fieldStates = d.states(at: now)
        out.epoch = d.epoch
        out.sequence = d.sequence
        out.backendVersion = d.version
        out.source = d.provider
        out.sampledNs = now
        out.refreshing = d.pending != nil
        out.refreshNs = health.lastRefreshNs
        if request.action == .health {
            out.health = health
            return out
        }
        if request.action == .explain {
            out.journal = Array(d.journal.suffix(16))
            return out
        }
        if event == .end || event == .gap { return out }
        let filter = request.bank.map { Set(d.desired.banks[$0 - 1].slots) }
        let scope = ViewScope(spaces: filter, instances: request.action == .snapshot)
        let view = d.project(scope)
        out.focus = view.focused
        out.displays = view.displays.map {
            Reply.Screen(
                id: "display.\($0.id.generation)", main: $0.main, builtIn: $0.builtIn,
                x: $0.x, y: $0.y, width: $0.width, height: $0.height)
        }
        out.workspaces = view.workspaces.map {
            Reply.Row(
                id: $0.space.id, kind: $0.space.kind,
                display: $0.display.map { "display.\($0.generation)" }, visible: $0.visible,
                occupied: $0.occupied)
        }
        if request.action == .snapshot {
            out.windows = view.windows.map {
                Reply.WindowRow(generation: $0.id.generation, workspace: $0.workspace)
            }
        }
        let placementsCurrent =
            d.state(.topology, at: now).quality == .verified
            && d.state(.placement, at: now).quality == .verified
        out.banks = d.desired.banks.enumerated().compactMap { index, bank in
            guard request.bank == nil || request.bank == index + 1 else { return nil }
            let ids = Set(bank.slots.compactMap { d.workspace($0, scope: scope)?.display })
            let result: String
            if !placementsCurrent || ids.isEmpty {
                result = "unknown"
            } else if ids.count > 1 {
                result = "split"
            } else if let screen = view.displays.first(where: { ids.contains($0.id) }) {
                if (bank.role == .laptop) == screen.builtIn {
                    result = "matched"
                } else {
                    result = view.displays.count == 1 ? "fallback" : "mismatch"
                }
            } else {
                result = "unknown"
            }
            return Reply.Assignment(role: bank.role, state: result)
        }
        return out
    }
}
