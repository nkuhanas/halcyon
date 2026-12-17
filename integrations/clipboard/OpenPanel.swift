import AppKit
import ApplicationServices
import Carbon
import Darwin
import Foundation
import SuiteLink
import SuiteModel

/// Never infer a file from row text, screen coordinates or a basename.
package struct PanelFiles: Equatable, Sendable {
    package let paths: [String]
    package let destination: String

    package init?(_ paths: [String]) {
        guard Clip.valid(paths), paths.count <= 32, Set(paths).count == paths.count,
              let first = paths.first else { return nil }
        let parent = (first as NSString).deletingLastPathComponent
        guard paths.allSatisfy({ !(($0 as NSString).lastPathComponent.isEmpty)
            && $0 == ($0 as NSString).standardizingPath && ($0 as NSString).deletingLastPathComponent == parent
            && !$0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        }) else { return nil }
        self.paths = paths
        destination = paths.count == 1 ? first : parent
    }

    package func exact(_ selected: [String]) -> Bool {
        selected.count == paths.count && Set(selected.map { Data($0.utf8) }) == Set(paths.map { Data($0.utf8) })
    }

    package func indices(in rows: [String?]) -> [Int]? {
        let wanted = Set(paths.map { Data($0.utf8) })
        let found = rows.indices.filter { index in
            rows[index].map { wanted.contains(Data($0.utf8)) } == true
        }
        return exact(found.compactMap { rows[$0] }) ? found : nil
    }
}

private struct Birth: Equatable {
    let pid: pid_t
    let stamp: UInt64

    init?(_ pid: pid_t) {
        var p = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: p))
        guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &p, size) == size,
              p.pbi_uid == getuid(), p.pbi_start_tvsec > 0 else { return nil }
        self.pid = pid
        stamp = p.pbi_start_tvsec * 1_000_000 + p.pbi_start_tvusec
    }
}

private struct FileIdentity: Equatable {
    let volume: dev_t
    let node: ino_t
    let birth: timespec

    init?(_ path: String) {
        var s = stat()
        guard lstat(path, &s) == 0, s.st_mode & S_IFMT == S_IFREG else { return nil }
        volume = s.st_dev
        node = s.st_ino
        birth = s.st_birthtimespec
    }

    static func == (l: Self, r: Self) -> Bool {
        l.volume == r.volume && l.node == r.node && l.birth.tv_sec == r.birth.tv_sec
            && l.birth.tv_nsec == r.birth.tv_nsec
    }
}

/// The keyboard transforms only the physical paste gesture into Go to Folder,
/// and only after a fresh modal match. All further work stays in this actor.
/// A missing AXURL, a slow app or a change of panel leaves submission to the owner.
private actor OpenPanel {
    // A delayed AX peer or a disconnected volume must never occupy a
    // cooperative executor thread or block the input tap.
    private let queue = DispatchSerialQueue(label: "io.halcyon.input.picker", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private struct Match {
        let process: Birth
        let app, panel: AXUIElement
        let files: PanelFiles
        let identities: [FileIdentity]
        let ticket: FileTicket
        let generation: UInt64
    }
    private var match: Match?
    private var deadline: UInt64 = 0

    private func available(_ node: AXUIElement) -> Bool {
        !Task.isCancelled && PacketIO.now < deadline && AXUIElementSetMessagingTimeout(node, 0.08) == .success
    }

    private func read(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
        guard available(node) else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, key as CFString, &value) == .success else { return nil }
        return value
    }

    private func element(_ node: AXUIElement, _ key: String) -> AXUIElement? {
        guard let raw = read(node, key), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }

    private func children(_ node: AXUIElement, _ key: String, limit: Int) -> [AXUIElement]? {
        guard available(node) else { return nil }
        var values: CFArray?
        guard AXUIElementCopyAttributeValues(node, key as CFString, 0, limit + 1, &values) == .success,
              let values, CFArrayGetCount(values) <= limit else { return nil }
        return values as? [AXUIElement]
    }

    private func panel(_ app: AXUIElement) -> AXUIElement? {
        guard let value = element(app, "AXFocusedWindow"),
              read(value, "AXIdentifier") as? String == "open-panel",
              read(value, "AXRole") as? String == "AXWindow",
              read(value, "AXSubrole") as? String == "AXDialog",
              read(value, "AXModal") as? Bool == true else { return nil }
        return value
    }

    private func present(_ process: Birth, _ ticket: FileTicket) -> Bool {
        !Task.isCancelled && PacketIO.now < deadline && !IsSecureEventInputEnabled()
            && Birth(process.pid) == process && ticket.valid(change: NSPasteboard.general.changeCount, at: PacketIO.now)
            && NSWorkspace.shared.frontmostApplication?.processIdentifier == process.pid
    }

    // Require a positive match to the original dialog without a nested
    // sheet. Otherwise the physical gesture keeps its ordinary meaning.
    private func bare(_ panel: AXUIElement) -> Bool {
        guard let items = children(panel, "AXChildren", limit: 64) else { return false }
        for item in items {
            guard let role = read(item, "AXRole") as? String, role != "AXSheet" else { return false }
        }
        return true
    }

    func inspect(_ ticket: FileTicket, front: pid_t, generation: UInt64) -> Bool {
        deadline = PacketIO.now + 170_000_000
        guard let process = Birth(front), present(process, ticket), AXIsProcessTrusted(),
              let files = PanelFiles(ticket.paths) else { return false }
        let app = AXUIElementCreateApplication(front)
        guard let panel = panel(app), bare(panel) else { return false }
        let ids = files.paths.compactMap(FileIdentity.init)
        guard ids.count == files.paths.count, present(process, ticket) else { return false }
        match = Match(process: process, app: app, panel: panel, files: files,
                      identities: ids, ticket: ticket, generation: generation)
        return true
    }

    func discard(_ generation: UInt64) {
        if match?.generation == generation { match = nil }
    }

    private func current(_ target: Match) -> Bool {
        guard present(target.process, target.ticket),
              let active = panel(target.app), CFEqual(active, target.panel) else { return false }
        return PacketIO.now < deadline && !Task.isCancelled
    }

    private func sheet(_ target: Match) -> (AXUIElement, AXUIElement)? {
        guard let focus = element(target.app, "AXFocusedUIElement"),
              ["AXTextField", "AXComboBox"].contains(read(focus, "AXRole") as? String ?? "") else { return nil }
        var node = focus
        var sheet: AXUIElement?
        for _ in 0..<14 {
            guard let parent = element(node, "AXParent") else { return nil }
            if CFEqual(parent, target.panel) { return sheet.map { (focus, $0) } }
            if read(parent, "AXRole") as? String == "AXSheet" { sheet = parent }
            node = parent
        }
        return nil
    }

    private func enter(_ target: Match) -> Bool {
        for _ in 0..<24 {
            guard present(target.process, target.ticket) else { return false }
            if let (field, sheet) = sheet(target) {
                var canWrite = DarwinBoolean(false)
                guard available(field), AXUIElementIsAttributeSettable(field, "AXValue" as CFString, &canWrite) == .success,
                      canWrite.boolValue, let again = self.sheet(target), CFEqual(again.0, field), CFEqual(again.1, sheet),
                      present(target.process, target.ticket),
                      AXUIElementSetAttributeValue(field, "AXValue" as CFString,
                                                 target.files.destination as CFString) == .success,
                      read(field, "AXValue") as? String == target.files.destination,
                      let still = element(target.app, "AXFocusedUIElement"), CFEqual(still, field),
                      present(target.process, target.ticket) else { return false }
                if let button = element(sheet, "AXDefaultButton"), read(button, "AXEnabled") as? Bool == true {
                    guard present(target.process, target.ticket) else { return false }
                    return AXUIElementPerformAction(button, "AXPress" as CFString) == .success
                }
                return AXUIElementPerformAction(field, "AXConfirm" as CFString) == .success
            }
            usleep(20_000)
        }
        return false
    }

    private func findList(_ panel: AXUIElement) -> AXUIElement? {
        var work = [panel]
        for _ in 0..<160 {
            guard let node = work.popLast(), PacketIO.now < deadline else { return nil }
            if read(node, "AXIdentifier") as? String == "ListView",
               ["AXTable", "AXOutline"].contains(read(node, "AXRole") as? String ?? "") { return node }
            if let items = children(node, "AXChildren", limit: 64), work.count + items.count <= 256 {
                work += items.reversed()
            }
        }
        return nil
    }

    private func path(_ row: AXUIElement) -> String? {
        var work = [row]
        var found: String?
        for _ in 0..<12 {
            guard let node = work.popLast() else { return found }
            if let raw = read(node, "AXURL") {
                guard let url = (raw as? URL) ?? (raw as? String).flatMap({ URL(string: $0) }),
                      url.isFileURL, url.host?.isEmpty != false, url.query == nil, url.fragment == nil,
                      found.map({ $0.utf8.elementsEqual(url.path.utf8) }) ?? true else { return nil }
                found = url.path
            }
            if let items = children(node, "AXChildren", limit: 8), work.count + items.count <= 12 { work += items }
        }
        return work.isEmpty ? found : nil
    }

    private func selected(_ list: AXUIElement, _ target: Match) -> Bool {
        guard let rows = children(list, "AXSelectedRows", limit: 32),
              rows.count == target.files.paths.count else { return false }
        return target.files.exact(rows.compactMap(path))
    }

    // Unresolved rows can become available after the sheet closes.
    // Once a write was attempted its outcome may be uncertain. Never
    // reissue that write, including if readback times out.
    private func select(_ list: AXUIElement, _ target: Match) -> Bool? {
        if selected(list, target) { return true }
        guard let rows = children(list, "AXRows", limit: 256),
              let indices = target.files.indices(in: rows.map(path)) else { return nil }
        guard target.files.paths.compactMap(FileIdentity.init) == target.identities,
              current(target), bare(target.panel), available(list),
              AXUIElementSetAttributeValue(list, "AXSelectedRows" as CFString,
                                            indices.map { rows[$0] } as CFArray) == .success else { return false }
        return selected(list, target)
    }

    func finish(_ generation: UInt64) -> ServiceResult {
        guard let target = match, target.generation == generation else { return .changed }
        defer { match = nil }
        deadline = PacketIO.now + 2_200_000_000
        guard target.files.paths.compactMap(FileIdentity.init) == target.identities,
              enter(target) else { return .unconfirmed }
        for _ in 0..<24 {
            usleep(25_000)
            guard present(target.process, target.ticket) else { return .changed }
            guard current(target), bare(target.panel), let list = findList(target.panel),
                  let selectedOnce = select(list, target) else { continue }
            guard selectedOnce else { return .unconfirmed }
            guard target.files.paths.compactMap(FileIdentity.init) == target.identities,
                  let button = element(target.panel, "AXDefaultButton"),
                  read(button, "AXEnabled") as? Bool == true, selected(list, target), current(target),
                  bare(target.panel), present(target.process, target.ticket) else {
                return .changed
            }
            guard AXUIElementPerformAction(button, "AXPress" as CFString) == .success else { return .unconfirmed }
            // The observed effect is dismissal of this panel only. Do not
            // claim that a browser accepted, uploaded or transmitted a file.
            for _ in 0..<12 {
                usleep(25_000)
                guard present(target.process, target.ticket) else { return .unconfirmed }
                if let windows = children(target.app, "AXWindows", limit: 128),
                   !windows.contains(where: { CFEqual(target.panel, $0) }) { return .confirmed }
            }
            return .unconfirmed
        }
        return .unconfirmed
    }
}

/// A short probe exists only with a live ticket in a profile-eligible app.
/// A late switch or a probe miss leaves native Command+V on the original event.
@MainActor package final class Picker {
    private let panel = OpenPanel()
    private var current: FileTicket?
    private var generation: UInt64 = 0
    private var readyUntil: UInt64 = 0
    private var probe: Task<Void, Never>?
    private var effect: Task<Void, Never>?
    private var expiry: DispatchWorkItem?
    package var report: ((ServiceResult) -> Void)?
    package var expired: (() -> Void)?

    package init() {}

    package func stage(_ ticket: FileTicket?) {
        cancel()
        current = ticket
        if let ticket {
            let expiry = DispatchWorkItem { [weak self] in
                guard let self, current == ticket else { return }
                cancel()
                expired?()
            }
            self.expiry = expiry
            let now = PacketIO.now
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(ticket.expires - min(ticket.expires, now)) / 1e9,
                                          execute: expiry)
        }
    }

    private func reset() {
        let old = generation
        generation &+= 1
        readyUntil = 0
        probe?.cancel()
        probe = nil
        if let effect {
            effect.cancel()
            self.effect = nil
            report?(.unconfirmed)
        }
        Task { [panel] in await panel.discard(old) }
    }

    package func cancel() {
        if current != nil || effect != nil { reset() }
        current = nil
        expiry?.cancel()
        expiry = nil
    }

    package func follow(front: pid_t, eligible: Bool) {
        guard current != nil || effect != nil else { return }
        reset()
        guard front > 1, eligible, let ticket = current else { return }
        let token = generation
        probe = Task { [weak self, panel] in
            var round = 0
            while !Task.isCancelled, PacketIO.now < ticket.expires {
                let started = PacketIO.now
                let ready = await panel.inspect(ticket, front: front, generation: token)
                guard !Task.isCancelled, let self, token == self.generation else { return }
                self.readyUntil = ready ? started + 450_000_000 : 0
                round += 1
                do { try await Task.sleep(for: .milliseconds(ready ? 275 : round < 4 ? 100 : 900)) }
                catch { return }
            }
        }
    }

    /// No AX, AppKit or pasteboard calls here. This runs in the event tap.
    package func consume() -> Bool {
        guard let ticket = current else { return false }
        let now = PacketIO.now
        guard now < readyUntil && now < ticket.expires else { cancel(); return false }
        current = nil
        expiry?.cancel()
        expiry = nil
        probe?.cancel()
        probe = nil
        let token = generation
        effect = Task { [weak self, panel] in
            guard let self, token == self.generation else { return }
            self.report?(.working)
            let result = await panel.finish(token)
            guard token == self.generation else { return }
            self.effect = nil
            self.report?(result)
        }
        return true
    }
}
