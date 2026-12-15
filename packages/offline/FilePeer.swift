import AppWorkflows
import DesktopCore

// The synthetic file manager is the independent peer. Only the adapter
// checks postconditions. A transport acknowledgement is not a hover.
struct FilePeer: YaziTransport {
    var tabs: [SimulatedYazi.Address: SimulatedYazi.Tab]
    let ignore: Bool
    private(set) var now: Tick = 1

    mutating func snapshot() throws(WorkflowIssue) -> [UInt8] {
        now += 1
        let state = YaziState(tabs: tabs.map { key, tab in
            let entries = tab.entries.enumerated().map { YaziFile($1, identity: UInt64($0 + 1)) }
            return YaziTabState(
                key, parent: tab.directory, active: key.tab == 3, loaded: tab.loaded, entries: entries,
                hover: entries.first(where: { $0.name == tab.hover })?.identity,
                selection: entries.filter { tab.selection.contains($0.name) }.map(\.identity))
        }, clipboard: 1, attention: 1)
        return try Readback(Stamp(epoch: 1, sequence: now), state).encoded()
    }

    mutating func nextEvent(until deadline: Tick) throws(WorkflowIssue) -> [UInt8]? {
        let key = SimulatedYazi.target
        guard now < deadline, let tab = tabs[key], !tab.loaded else { return nil }
        now += 1
        tabs[key]?.loaded = true
        return try YaziEvent.loadedLine(tab: key, parent: tab.directory)
    }

    mutating func submit(_ command: RevealCommand) -> Bool {
        let request = command.request
        guard command.barrier == Stamp(epoch: 1, sequence: now), now < request.deadline,
              let tab = tabs[request.tab], tab.loaded, request.tab.tab == 3,
              tab.directory.utf8.elementsEqual(request.parent.utf8),
              let index = tab.entries.firstIndex(where: { $0.utf8.elementsEqual(request.file.name.utf8) }),
              UInt64(index + 1) == request.file.identity, request.inventory == Set(tabs.keys),
              command.arguments == ["emit-to", String(request.tab.session), "reveal",
                                    tab.directory + "/" + tab.entries[index], "--no-dummy", "--tab=\(request.tab.tab)"]
        else { return false }
        now += 1
        if !ignore { tabs[request.tab]?.hover = tab.entries[index] }
        return true
    }
}
