import DesktopCore
import Foundation

package struct YaziTab: Codable, Hashable, Sendable {
    package let session, birth, tab: UInt64

    package init(_ session: UInt64, birth: UInt64, tab: UInt64) {
        self.session = session
        self.birth = birth
        self.tab = tab
    }

    var valid: Bool { session > 0 && birth > 0 && tab > 0 }
}

package struct YaziFile: Codable, Equatable, Sendable {
    // The independently observed file lifetime is separate from its label.
    package let identity: UInt64
    package let name: String

    package init(_ name: String, identity: UInt64) {
        self.name = name
        self.identity = identity
    }

    var valid: Bool {
        identity > 0 && (1...1_024).contains(name.utf8.count) && name != "." && name != ".."
            && !name.utf8.contains(0) && !name.utf8.contains(47)
    }

    package static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.identity == rhs.identity && lhs.name.utf8.elementsEqual(rhs.name.utf8)
    }
}

package struct YaziTabState: Codable, Sendable {
    package let address: YaziTab
    package let parent: String
    package let active, loaded: Bool
    package let entries: [YaziFile]
    package let hover: UInt64?
    package let selection: [UInt64]

    package init(_ address: YaziTab, parent: String, active: Bool, loaded: Bool, entries: [YaziFile],
                 hover: UInt64?, selection: [UInt64]) {
        self.address = address
        self.parent = parent
        self.active = active
        self.loaded = loaded
        self.entries = entries
        self.hover = hover
        self.selection = selection
    }

    var valid: Bool {
        let files = Set(entries.map(\.identity))
        return address.valid && safeParent(parent) && entries.count <= 512 && entries.allSatisfy(\.valid)
            && files.count == entries.count && Set(entries.map { Array($0.name.utf8) }).count == entries.count
            && Set(selection).count == selection.count && files.isSuperset(of: selection)
            && (hover.map(files.contains) ?? true)
    }

    func sameState(as other: Self) -> Bool {
        address == other.address && parent.utf8.elementsEqual(other.parent.utf8) && active == other.active
            && loaded == other.loaded && entries == other.entries && hover == other.hover
            && Set(selection) == Set(other.selection)
    }
}

private func safeParent(_ path: String) -> Bool {
    guard (1...4_096).contains(path.utf8.count), path.utf8.first == 47, !path.utf8.contains(0) else { return false }
    return path == "/" || path.utf8.dropFirst().split(separator: 47, omittingEmptySubsequences: false)
        .allSatisfy { !$0.isEmpty && !$0.elementsEqual([46]) && !$0.elementsEqual([46, 46]) }
}

package struct YaziState: Codable, Sendable {
    package let tabs: [YaziTabState]
    package let clipboard, attention: UInt64

    package init(tabs: [YaziTabState], clipboard: UInt64, attention: UInt64) {
        self.tabs = tabs
        self.clipboard = clipboard
        self.attention = attention
    }

    func target(_ reveal: RevealRequest) throws(WorkflowIssue) -> YaziTabState {
        guard !tabs.isEmpty, tabs.count <= 32, tabs.allSatisfy(\.valid), Set(tabs.map(\.address)).count == tabs.count
        else { throw .malformed }
        let matches = tabs.filter { $0.address.session == reveal.tab.session }
        guard !matches.isEmpty, matches.allSatisfy({ $0.address.birth == reveal.tab.birth })
        else { throw .wrongReceiver }
        guard let tab = matches.first(where: { $0.address == reveal.tab }), tab.active,
              matches.lazy.filter(\.active).count == 1 else { throw .wrongTab }
        guard Set(tabs.map(\.address)) == reveal.inventory else { throw .lostEvidence }
        guard tab.parent.utf8.elementsEqual(reveal.parent.utf8) else { throw .wrongParent }
        guard !tab.loaded || tab.entries.contains(reveal.file) else { throw .missingFile }
        return tab
    }

    func preserve(_ prior: Self, for tab: YaziTab) throws(WorkflowIssue) {
        guard attention == prior.attention else { throw .attentionChanged }
        guard clipboard == prior.clipboard else { throw .clipboardChanged }
        guard tabs.count == prior.tabs.count else { throw .decoyChanged }
        for before in prior.tabs {
            guard let after = tabs.first(where: { $0.address == before.address }) else { throw .decoyChanged }
            if before.address == tab {
                guard Set(before.selection) == Set(after.selection) else { throw .selectionChanged }
            } else if !after.sameState(as: before) { throw .decoyChanged }
        }
    }
}

package struct RevealRequest: Sendable {
    package let operation: UInt64
    package let inventory: Set<YaziTab>
    package let tab: YaziTab
    package let parent: String
    package let file: YaziFile
    package let deadline: Tick

    package init(operation: UInt64, tab: YaziTab, inventory: Set<YaziTab>, parent: String, file: YaziFile, deadline: Tick) {
        self.inventory = inventory
        self.operation = operation
        self.tab = tab
        self.parent = parent
        self.file = file
        self.deadline = deadline
    }

    var validInventory: Bool {
        (1...32).contains(inventory.count) && inventory.contains(tab) && inventory.allSatisfy(\.valid)
            && Dictionary(grouping: inventory, by: \.session).values.allSatisfy { Set($0.map(\.birth)).count == 1 }
    }
    var validParent: Bool { safeParent(parent) }
    var path: String { (parent == "/" ? "/" : parent + "/") + file.name }
}

// A prepared command includes the independent, current load barrier and
// receiver birth. The argument vector alone is never dispatch authority.
package struct RevealCommand: Sendable {
    package let request: RevealRequest
    package let barrier: Stamp

    package var arguments: [String] {
        ["emit-to", String(request.tab.session), "reveal", request.path, "--no-dummy", "--tab=\(request.tab.tab)"]
    }
}

package protocol YaziTransport {
    var now: Tick { get }
    mutating func snapshot() throws(WorkflowIssue) -> [UInt8]
    mutating func nextEvent(until deadline: Tick) throws(WorkflowIssue) -> [UInt8]?
    // Must atomically compare the barrier, target lifetime, active tab and
    // deadline at the private peer. False means definitively not submitted.
    mutating func submit(_ command: RevealCommand) throws(WorkflowIssue) -> Bool
}

// DDS headers use comma delimiters. The fourth field is a JSON object
// that may itself contain commas or non-ASCII path bytes.
package struct YaziEvent: Sendable {
    package let kind: String
    package let session, tab: UInt64
    package let path: String
    package let loaded: Bool

    private struct Body: Codable {
        let tab: UInt64
        let url: String
        let stage: String?
    }

    package static func loadedLine(tab: YaziTab, parent: String) throws(WorkflowIssue) -> [UInt8] {
        let body = Body(tab: tab.tab, url: parent, stage: "Loaded")
        guard let encoded = try? JSONEncoder().encode(body) else { throw .malformed }
        return Array("load,0,\(tab.session),".utf8) + encoded
    }

    package static func parse(_ raw: [UInt8]) throws(WorkflowIssue) -> Self {
        guard raw.count <= 16_384 else { throw .overflow }
        let fields = raw.split(separator: 44, maxSplits: 3, omittingEmptySubsequences: false)
        guard fields.count == 4, let kind = String(bytes: fields[0], encoding: .utf8),
              kind == "load" || kind == "hover",
              let sender = UInt64(String(decoding: fields[2], as: UTF8.self)), sender > 0,
              let body = try? JSONDecoder().decode(Body.self, from: Data(fields[3])),
              body.tab > 0, !body.url.isEmpty, !body.url.utf8.contains(0)
        else { throw .malformed }
        return YaziEvent(kind: kind, session: sender, tab: body.tab, path: body.url,
                         loaded: kind == "load" && body.stage == "Loaded")
    }
}
