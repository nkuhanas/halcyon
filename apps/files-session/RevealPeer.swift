import AppWorkflows
import DesktopCore
import Foundation

package struct FileWitness: Equatable, Sendable {
    package let attention: UInt64
    package let clipboard: UInt64
    package init(attention: UInt64, clipboard: UInt64) {
        self.attention = attention
        self.clipboard = clipboard
    }
}

/// The same adapter drives the scratch pair and the registered single-window
/// service. The optional decoys are observation-only. No receiver is inferred
/// from the current terminal, active tab or basename.
package struct RevealPeer: YaziTransport {
    package typealias Fence = @Sendable () throws -> FileWitness
    private let clients: [YaziClient]
    private let target: FileTarget
    private let initial: [YaziCut]
    private let fence: Fence
    private let witness: FileWitness
    private var last: Stamp?
    private var issued = false
    private var references: [Data: UInt64] = [:]
    package let request: RevealRequest
    package private(set) var reads = 0
    package private(set) var writes = 0
    package private(set) var checked: [YaziCut] = []
    package var now: Tick { PrivateStore.now }

    package init(clients: [YaziClient], cuts: [YaziCut], target: FileTarget, deadline: UInt64,
                 witness: FileWitness, fence: @escaping Fence) throws {
        guard !clients.isEmpty, clients.count == cuts.count, clients.count <= 2,
              Set(clients.map(\.receiver.id)).count == clients.count,
              let name = target.name, target.current() else { throw FileIssue.invalidTarget }
        var inventory = Set<YaziTab>()
        for (client, cut) in zip(clients, cuts) {
            guard client.receiver.id == UInt64(cut.receiver), cut.token == client.receiver.marker else {
                throw FileIssue.receiver
            }
            for tab in cut.tabs {
                inventory.insert(YaziTab(client.receiver.id, birth: client.receiver.process.birth, tab: tab.id))
            }
        }
        guard cuts[0].idle, cuts[0].active.loaded else { throw FileIssue.loading }
        guard cuts[0].active.cwd.utf8.elementsEqual(target.parent.utf8) else { throw FileIssue.wrongTab }
        guard cuts[0].targetRow >= 0 else { throw FileIssue.capacity }
        guard cuts[0].targetRow > 0 else { throw FileIssue.invalidTarget }
        self.clients = clients
        initial = cuts
        self.target = target
        self.fence = fence
        self.witness = witness
        // These are attempt-local references. ID 1 is permanently bound to
        // target.file, whose device, inode and birth are checked at every cut.
        references[Data(FileTarget.join(target.parent, name).utf8)] = 1
        let r = clients[0].receiver
        request = RevealRequest(operation: UInt64.random(in: 1...UInt64.max),
            tab: YaziTab(r.id, birth: r.process.birth, tab: cuts[0].active.id),
            inventory: inventory, parent: target.parent, file: YaziFile(name, identity: 1), deadline: deadline)
    }

    private func verifyFence() throws(WorkflowIssue) -> FileWitness {
        guard now < request.deadline else { throw .expired }
        guard target.current() else { throw .missingFile }
        guard clients.allSatisfy({ $0.receiver.alive }) else { throw .wrongReceiver }
        let current: FileWitness
        do { current = try fence() }
        catch { throw .lostEvidence }
        guard current.attention == witness.attention else { throw .attentionChanged }
        guard current.clipboard == witness.clipboard else { throw .clipboardChanged }
        return current
    }

    private mutating func sample() throws(WorkflowIssue) -> [YaziCut] {
        _ = try verifyFence()
        var result: [YaziCut] = []
        for (index, peer) in clients.enumerated() {
            let value: YaziCut
            do { value = try peer.read(name: index == 0 ? target.name : nil, until: request.deadline) }
            catch { throw .lostEvidence }
            reads += 1
            let old = initial[index]
            guard old.index == value.index, old.tabs.map(\.id) == value.tabs.map(\.id) else { throw .wrongTab }
            for (before, after) in zip(old.tabs, value.tabs) {
                if index != 0 || before.id != request.tab.tab {
                    guard before == after else { throw .decoyChanged }
                    continue
                }
                guard value.idle, after.loaded, after.cwd.utf8.elementsEqual(target.parent.utf8),
                      value.targetRow == initial[0].targetRow, before.count == after.count else { throw .stale }
                guard after.selected.utf8.elementsEqual(before.selected.utf8) else { throw .selectionChanged }
                if !issued && after != before { throw .stale }
            }
            result.append(value)
        }
        _ = try verifyFence()
        return result
    }

    private mutating func entry(_ path: String) -> YaziFile {
        let key = Data(path.utf8)
        let id = references[key] ?? UInt64(references.count + 1)
        references[key] = id
        return YaziFile(URL(fileURLWithPath: path, isDirectory: false).lastPathComponent, identity: id)
    }

    package mutating func snapshot() throws(WorkflowIssue) -> [UInt8] {
        let values = try sample()
        var rows: [YaziTabState] = []
        for (index, cut) in values.enumerated() {
            let receiver = clients[index].receiver
            for tab in cut.tabs {
                let address = YaziTab(receiver.id, birth: receiver.process.birth, tab: tab.id)
                // Project only the independently witnessed target, hover and
                // selected entries. No need to copy an entire Downloads folder.
                var entries: [UInt64: YaziFile] = [:]
                if address == request.tab { entries[1] = request.file }
                let hover = tab.hover.isEmpty ? nil : entry(tab.hover)
                if let hover { entries[hover.identity] = hover }
                var selection: [UInt64] = []
                for path in tab.selection {
                    let file = entry(path)
                    entries[file.identity] = file
                    selection.append(file.identity)
                }
                rows.append(YaziTabState(address, parent: tab.cwd, active: cut.active.id == tab.id,
                    loaded: tab.loaded, entries: entries.values.sorted { $0.identity < $1.identity },
                    hover: hover?.identity, selection: selection))
            }
        }
        let stamp = Stamp(epoch: clients[0].receiver.process.birth, sequence: (last?.sequence ?? 0) + 1)
        last = stamp
        checked = values
        return try Readback(stamp, YaziState(tabs: rows, clipboard: witness.clipboard,
                                             attention: witness.attention)).encoded()
    }

    // Load is established before construction by a bounded set of direct reads.
    // The peer does not invent DDS history when an application is unresponsive.
    package mutating func nextEvent(until deadline: Tick) throws(WorkflowIssue) -> [UInt8]? { nil }

    package mutating func submit(_ command: RevealCommand) throws(WorkflowIssue) -> Bool {
        guard !issued, last == command.barrier, command.request.operation == request.operation,
              command.request.tab == request.tab, command.request.inventory == request.inventory,
              command.request.parent.utf8.elementsEqual(target.parent.utf8), command.request.file == request.file,
              command.request.deadline == request.deadline else { return false }
        // The remote program has no compare-and-swap. Recheck every field at
        // the last local boundary, then require a separate post-dispatch read.
        guard let ready = try? sample(), ready == checked, now < request.deadline else { return false }
        issued = true
        writes += 1
        do {
            try clients[0].reveal(command.arguments, tab: request.tab.tab, target: target, until: request.deadline)
        } catch { throw .lostEvidence }
        return true
    }

    package mutating func run() -> WorkflowResult {
        var workflow = YaziReveal(request)
        return workflow.run(using: &self)
    }
}
