import Foundation

/// The launcher's half of the rail link. A launcher key reaches the WM, which
/// sends the bar a snapshot of managed windows. The bar answers with requests
/// that the WM checks against that snapshot. Titles never leave memory.
package enum LauncherMode: String, Codable, Sendable { case search, windows }

package struct LauncherWindow: Codable, Sendable, Equatable {
    package let id: UInt64
    package let bundle: String
    package let app: String
    package let slot: Int
    /// Focus order. 0 is the most recently focused window.
    package let rank: Int

    package init(id: UInt64, bundle: String, app: String, slot: Int, rank: Int) {
        self.id = id
        self.bundle = bundle
        self.app = app
        self.slot = slot
        self.rank = rank
    }
}

package struct LauncherSnapshot: Codable, Sendable {
    package let mode: LauncherMode
    package let revision: UInt64
    package let windows: [LauncherWindow]
    /// Whether the window focused when the launcher opened floats. Nil without one.
    package let floating: Bool?

    package init(mode: LauncherMode, revision: UInt64, windows: [LauncherWindow], floating: Bool? = nil) {
        self.mode = mode
        self.revision = revision
        self.windows = windows
        self.floating = floating
    }
}

package struct LauncherTitles: Codable, Sendable {
    package struct Item: Codable, Sendable, Equatable {
        package let id: UInt64
        package let title: String
        package init(id: UInt64, title: String) {
            self.id = id
            self.title = title
        }
    }
    package let revision: UInt64
    package let items: [Item]

    package init(revision: UInt64, items: [Item]) {
        self.revision = revision
        self.items = items
    }
}

/// Every request names the snapshot it was made from. The WM refuses any
/// other revision, any window outside that snapshot and any unlisted route.
package enum LauncherRequest: Codable, Sendable, Equatable {
    case titles(revision: UInt64, ids: [UInt64])
    case window(revision: UInt64, id: UInt64)
    case launch(revision: UInt64, bundle: String)
    case action(revision: UInt64, route: String)
    /// A new terminal in a directory from terminal history. Nothing is typed or run.
    case terminal(revision: UInt64, directory: String)

    package var revision: UInt64 {
        switch self {
        case .titles(let r, _), .window(let r, _), .launch(let r, _), .action(let r, _), .terminal(let r, _): r
        }
    }
}

/// WM to bar. A page stays a bare frame, as before the launcher.
package enum RailDelivery: Decodable, Sendable {
    case page(NativeRail), launcher(LauncherSnapshot), titles(LauncherTitles)

    private enum Keys: String, CodingKey { case launcher, titles }

    package init(from decoder: Decoder) throws {
        let keyed = try decoder.container(keyedBy: Keys.self)
        if let snapshot = try keyed.decodeIfPresent(LauncherSnapshot.self, forKey: .launcher) {
            self = .launcher(snapshot)
        } else if let titles = try keyed.decodeIfPresent(LauncherTitles.self, forKey: .titles) {
            self = .titles(titles)
        } else {
            self = .page(try NativeRail(from: decoder))
        }
    }
}

/// Bar to WM. A workspace click stays a bare frame.
package enum RailRequest: Decodable, Sendable {
    case selection(NativeRail.Selection), launcher(LauncherRequest)

    private enum Keys: String, CodingKey { case launcher }

    package init(from decoder: Decoder) throws {
        let keyed = try decoder.container(keyedBy: Keys.self)
        if let request = try keyed.decodeIfPresent(LauncherRequest.self, forKey: .launcher) {
            self = .launcher(request)
        } else {
            self = .selection(try NativeRail.Selection(from: decoder))
        }
    }
}

/// Snapshot and title frames exceed the 4 KiB page limit. Only the bar's
/// stream from the authenticated WM accepts them.
package let launcherFrameLimit = 262_144
