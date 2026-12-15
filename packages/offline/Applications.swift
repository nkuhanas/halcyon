import DesktopCore
import WindowPlanner
import Delegation

// The fixture keeps execution and presentation separate. Titles and document
// names are synthetic. Neither string is an execution target.
struct WindowContent: Equatable, Sendable {
    let kind: AppKind
    let title: String
    var detail: String
    var inputs = 0
}

struct LaunchTicket: Sendable {
    let serial: UInt64
    let destination: SpaceID
    let anchor: WindowID?
    let process, birth: UInt64
    let attention: AttentionTicket
    let due, expires: Int
}

package struct SimulatedYazi: Equatable, Sendable {
    package struct Address: Hashable, Sendable {
        package let session, birth, tab: Int
        package init(_ session: Int, birth: Int, tab: Int) {
            self.session = session
            self.birth = birth
            self.tab = tab
        }
    }

    package struct Tab: Equatable, Sendable {
        package let directory: String
        package let entries: [String]
        package var loaded: Bool
        package var hover: String?
        package let selection: Set<String>
    }

    package static let target = Address(2, birth: 9, tab: 3)
    package static let directory = "/work/Halcyon"
    package static let item = "Design review.md"
    package private(set) var tabs: [Address: Tab]

    package init() {
        let files = ["README.md", Self.item, "Notes, Δ.md"]
        let first = Tab(directory: Self.directory, entries: files, loaded: true, hover: files[0], selection: [files[0]])
        let other = Tab(directory: "/work/Archive", entries: files, loaded: true, hover: files[2], selection: [])
        let cold = Tab(directory: Self.directory, entries: files, loaded: false, hover: nil, selection: [files[0]])
        tabs = [Address(1, birth: 5, tab: 3): first, Address(2, birth: 9, tab: 1): other, Self.target: cold]
    }

    @discardableResult
    package mutating func reveal(_ address: Address, directory: String, item: String, ignore: Bool = false) -> Bool {
        guard var tab = tabs[address], tab.directory == directory, tab.entries.contains(item) else { return false }
        let previous = tabs
        // An explicit fixture load barrier precedes the simulated request.
        if !tab.loaded { tab.loaded = true }
        if !ignore { tab.hover = item }
        tabs[address] = tab
        guard let checked = tabs[address], checked.loaded, checked.hover == item,
            checked.selection == previous[address]?.selection else { return false }
        return previous.allSatisfy { $0.key == address || tabs[$0.key] == $0.value }
    }
}

struct TaskContext: Sendable {
    let project = "J"
    let task = "T"
    let serverBirth: UInt64 = 41
    let pane = 3
    let processBirth: UInt64 = 6
    var presentation: WindowID?
    private(set) var progress = 0

    mutating func step() { progress += 1 }
    var summary: String { presentation == nil ? "Build running · detached" : "Build running · pane \(pane)" }
}

// Agent semantic operations have their own readback. Missing observation leaves
// the last confirmed view intact even if the independent simulated model changed.
struct ModelStore: Sendable {
    private(set) var source = Stamp(epoch: 1, sequence: 0)
    private var device: [LeaseWindow: UInt64] = [:]
    private(set) var confirmed: [LeaseWindow: UInt64] = [:]

    mutating func introduce(_ targets: Set<LeaseWindow>) {
        for target in targets where device[target] == nil {
            device[target] = 1
            confirmed[target] = 1
        }
    }
    mutating func edit(_ target: LeaseWindow) { device[target]? += 1 }
    mutating func read(_ target: LeaseWindow) -> UInt64? {
        guard let observed = device[target], source.sequence < .max else { return nil }
        source = Stamp(epoch: source.epoch, sequence: source.sequence + 1)
        confirmed[target] = observed
        return observed
    }
}
