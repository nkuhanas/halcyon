import BarChild
import DesktopProfile
import Foundation

package struct TabCut: Decodable, Sendable, Equatable {
    package let id: UInt64
    package let cwd, hover, selected: String
    package let loaded: Bool
    package let count, row: Int

    package var selection: [String] { selected.split(separator: "\0").map(String.init) }

    var valid: Bool {
        id > 0 && count >= 0 && row >= 0 && row <= max(0, count - 1)
            && cwd.hasPrefix("/") && !cwd.utf8.contains(0)
            && (hover.isEmpty || hover.hasPrefix("/")) && !hover.utf8.contains(0)
            && selection.count <= 128 && selection.allSatisfy { $0.hasPrefix("/") }
            && selected == selection.joined(separator: "\0")
            && Set(selection.map { Data($0.utf8) }).count == selection.count
    }

    package static func == (a: Self, b: Self) -> Bool {
        a.id == b.id && a.cwd.utf8.elementsEqual(b.cwd.utf8) && a.hover.utf8.elementsEqual(b.hover.utf8)
            && a.selected.utf8.elementsEqual(b.selected.utf8) && a.loaded == b.loaded
            && a.count == b.count && a.row == b.row
    }
}

package struct YaziCut: Decodable, Equatable, Sendable {
    package let tabs: [TabCut]
    package let index: Int
    let receiver, marker: String
    package let idle: Bool
    package let palette: String
    package let targetRow: Int

    package var active: TabCut { tabs[index - 1] }
    package var token: UUID? { UUID(uuidString: marker) }

    package static func decode(_ data: Data, receiver id: UInt64, marker expected: UUID) throws -> Self {
        // The exec envelope is a JSON string. Encoding once inside Yazi
        // preserves empty strings and tab order across the DDS value bridge.
        let decoder = JSONDecoder()
        guard data.count <= 65_536, let payload = try? decoder.decode(String.self, from: data),
              let value = try? decoder.decode(Self.self, from: Data(payload.utf8)),
              (1...9).contains(value.tabs.count), (1...value.tabs.count).contains(value.index),
              Set(value.tabs.map(\.id)).count == value.tabs.count, value.tabs.allSatisfy(\.valid),
              (-1...value.active.count).contains(value.targetRow)
        else { throw FileIssue.unreadable }
        guard value.receiver == String(id), value.token == expected else { throw FileIssue.receiver }
        return value
    }

    /// A tab creation must preserve every previous tab, including its hover.
    /// The sole addition must be the active, loaded destination.
    package func addsOneTab(to old: Self, parent: String) -> Bool {
        marker == old.marker && receiver == old.receiver && tabs.count == old.tabs.count + 1
            && index == old.index + 1 && tabs.enumerated().compactMap { $0.offset == index - 1 ? nil : $0.element } == old.tabs
            && !old.tabs.contains { $0.id == active.id } && active.cwd.utf8.elementsEqual(parent.utf8)
            && active.loaded && idle
    }
}

package struct YaziClient: Sendable {
    package static let version = "26.8.15"
    private static let ya = "/opt/homebrew/bin/ya"
    package let receiver: Receiver
    private let isolated: String?

    init(_ receiver: Receiver) {
        self.receiver = receiver
        isolated = nil
    }

    /// The qualification executable can address only a scratch socket, its
    /// own parent's Yazi children and a marker provided by that parent.
    package static func scratch(root: URL, pid: pid_t, id: UInt64, marker: UUID) throws -> Self {
        var info = stat()
        guard try PrivateStore.canonical(root.path) == root.path, root.deletingLastPathComponent().path == "/private/tmp",
              root.lastPathComponent.hasPrefix("hf."), lstat(root.path, &info) == 0,
              info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(), info.st_mode & 0o777 == 0o700,
              let process = ProcessLife(pid), ProcessLife.details(pid)?.pbi_ppid == UInt32(getppid()),
              id == 881 || id == 882 else { throw FileIssue.receiver }
        let entry = Receiver(id: id, marker: marker, process: process, terminal: nil, profile: "scratch")
        guard entry.alive else { throw FileIssue.stale }
        return Self(entry, root: root.path)
    }

    private init(_ entry: Receiver, root: String) {
        receiver = entry
        isolated = root
    }

    package static func checkTools() throws {
        for tool in [Self.ya, DesktopTerminal.yazi] {
            let bytes = try BarChild.capture(tool, ["--version"], timeout: 450_000_000, limit: 4_096)
            let parts = String(decoding: bytes, as: UTF8.self).split(whereSeparator: \.isWhitespace)
            guard parts.count >= 3, parts[1] == "Version:", parts[2] == version else { throw FileIssue.unsupported }
        }
    }

    private func call(_ arguments: [String], until deadline: UInt64) throws -> Data {
        guard receiver.alive else { throw FileIssue.stale }
        let now = PrivateStore.now
        guard now < deadline else { throw FileIssue.timeout }
        do {
            return try BarChild.capture(Self.ya, arguments, timeout: min(450_000_000, deadline - now),
                                        limit: 65_536, receiver: receiver.id, isolatedRoot: isolated)
        } catch ChildError.timeout { throw FileIssue.timeout }
        catch { throw FileIssue.offline }
    }

    /// A read-only expression for Yazi's own interpreter. The only input is
    /// a byte string rendered exclusively as decimal escapes. No editor text,
    /// plugin code or caller-supplied expression is ever evaluated.
    package static func survey(_ name: String?) throws -> String {
        let bytes = (name ?? "").utf8
        guard bytes.count <= 512 else { throw FileIssue.capacity }
        let literal = bytes.map { String(format: "\\%03d", $0) }.joined()
        return #"""
        local tabs={} local target="\#(literal)" local row=0
        for i=1,#cx.tabs do
          local t=cx.tabs[i] local c=t.current local done,err=c.stage()
          if #t.selected>128 then return false end
          local s={}
          for _,f in pairs(t.selected) do s[#s+1]=tostring(f.url) end
          table.sort(s)
          if i==cx.tabs.idx and target~="" and done and not err then
            if #c.files>8192 then row=-1
            else
              for j=1,#c.files do if c.files[j].name==target then row=j break end end
            end
          end
          tabs[i]={id=t.id.value,cwd=tostring(c.cwd),hover=c.hovered and tostring(c.hovered.url) or "",
            loaded=not not (done and not err),selected=table.concat(s,"\0"),row=c.cursor,count=#c.files}
        end
        return ya.json_encode({tabs=tabs,index=cx.tabs.idx,receiver=os.getenv("YAZI_ID"),
          marker=os.getenv("HALCYON_FILES_ID"),targetRow=row,palette=th.halcyon and th.halcyon.palette or "",
          idle=tostring(cx.active.mode)=="normal" and cx.input.alt==nil and not cx.which.active})
        """#
    }

    package func read(name: String? = nil, until deadline: UInt64) throws -> YaziCut {
        let data = try call(["exec", "lua", Self.survey(name)], until: deadline)
        guard receiver.alive else { throw FileIssue.stale }
        return try YaziCut.decode(data, receiver: receiver.id, marker: receiver.marker)
    }

    func createTab(_ target: FileTarget, until deadline: UInt64) throws {
        guard !receiver.paletteOnly else { throw FileIssue.receiver }
        try target.check()
        _ = try call(["emit-to", String(receiver.id), "tab_create", target.parent, "--raw"], until: deadline)
    }

    func reveal(_ arguments: [String], tab: UInt64, target: FileTarget, until deadline: UInt64) throws {
        guard !receiver.paletteOnly, let name = target.name, arguments == ["emit-to", String(receiver.id), "reveal",
              FileTarget.join(target.parent, name), "--no-dummy", "--tab=\(tab)"] else { throw FileIssue.invalidTarget }
        try target.check()
        // Yazi's expander recognizes dollar expressions in a path. Disable
        // expansion for such names even when a shell is not involved.
        let literal = arguments[3].contains("$") ? ["--raw"] : []
        _ = try call(arguments + literal, until: deadline)
    }

    package func reload(theme: String, until deadline: UInt64) throws {
        let before = try read(until: deadline)
        _ = try call(["emit-to", String(receiver.id), "app:theme"], until: deadline)
        for _ in 0..<4 {
            let current = try read(until: deadline)
            guard current.tabs == before.tabs, current.index == before.index else { throw FileIssue.interrupted }
            if current.palette == theme { return }
            usleep(12_000)
        }
        throw FileIssue.noEffect
    }
}
