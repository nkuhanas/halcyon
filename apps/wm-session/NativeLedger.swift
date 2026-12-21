import BarSession
import Darwin
import DesktopCore
import Foundation
import OwnerDesktop
import Security
import Synchronization
import WindowPlanner

// A login-local hint, never a command journal. No titles, input, executable
// paths, activation requests, AX objects or former write grants are persisted.
package struct NativeLedger: Codable, Sendable, Equatable {
    fileprivate struct Box: Codable, Equatable, Sendable {
        let x, y, width, height: Int
        init(_ frame: Rect) {
            x = frame.x
            y = frame.y
            width = frame.width
            height = frame.height
        }
        var frame: Rect { Rect(x, y, width, height) }
    }

    package struct Home: Codable, Equatable, Sendable {
        let pid: pid_t
        let birth: UInt64
        let alias: UInt32
        let slot: Int
        let floating: Bool
        fileprivate let preferred: Box
        fileprivate let observed: Box
        fileprivate let parkedOn: Box?

        func identifies(_ id: ManagedWindow) -> Bool {
            UInt64(alias) == id.alias && UInt64(pid) == id.process && birth == id.birth
        }

        func confirmDisplacement(_ window: NativeWindow, row: ServerCut.Row, screens: [Screen],
                                 checking: () throws -> Void) -> ChangedFrame? {
            guard identifies(window.id), resident(window.id, frame: row.frame, screens: screens) == nil else { return nil }
            return try? ChangedFrame.confirm(window, row: row, checking: checking)
        }

        package func resident(_ id: ManagedWindow, frame: Rect, screens: [Screen],
                              confirmed: ChangedFrame? = nil) -> Resident? {
            // A move may straddle a rebind. Check the last observation
            // against its own display as well as the current topology.
            guard identifies(id), frame.valid,
                  observed.frame.matches(frame) || Screen.parked(frame, on: screens)
                    || (confirmed?.id == id && confirmed?.frame == frame)
                    || Screen.parked(observed.frame, on: screens)
                    || parkedOn.map({ Screen.parked(observed.frame, at: $0.frame) }) == true
            else { return nil }
            return Resident(id, slot: slot, frame: preferred.frame, floating: floating)
        }
    }

    private let version: Int
    private let login: UInt32
    // V1 records written before profiles used the original 10 + 10 bank order.
    private let bankSlots: [[Int]]?
    private var banks: [[Int]] { bankSlots ?? LayoutPolicy.ownerBanks.map { $0.slots.compactMap(Slot.number) } }
    private let visible: [Int]
    // Only one bank is visible when folded. Remember both destinations so
    // a rebind does not quietly reset the other bank to its first number.
    private let rememberedSlots: [Int]?
    private let hadBuiltIn: Bool?
    private let selected: Int
    private let homes: [Home]
    // Omitted in older V1 files. A reservation cannot supply occupancy,
    // focus, or a handle. The next writer must independently match it.
    private let deferred: [Home]?
    private var saved: [Home] { deferred.map { homes + $0 } ?? homes }
    package var count: Int { homes.count }
    package var pendingCount: Int { deferred?.count ?? 0 }

    func remaining(after members: Set<ManagedWindow>) -> [UInt32: Home] {
        let aliases = Set(members.map(\.alias))
        return Dictionary(uniqueKeysWithValues: saved.compactMap {
            aliases.contains(UInt64($0.alias)) ? nil : ($0.alias, $0)
        })
    }
    private var holds: AdmissionHolds?

    package func admissions(guardian: pid_t, birth: UInt64) -> AdmissionHolds {
        if let holds, holds.valid, holds.belongs(to: guardian, birth: birth) { return holds }
        return AdmissionHolds(guardian: guardian, birth: birth)
    }

    package static func preserve(_ held: AdmissionHolds, at url: URL, login: UInt32) throws {
        guard held.valid, var ledger = read(url, login: login) else { throw WMFailure.incomplete }
        ledger.holds = held.count > 0 ? held : nil
        try ledger.save(url)
    }

    package init(_ desk: OwnerDesk, frames: [ManagedWindow: Rect], login: UInt32,
                 pending: [UInt32: Home] = [:]) throws {
        version = 1
        self.login = login
        bankSlots = desk.layout.policy.banks.map { $0.slots.compactMap(Slot.number) }
        selected = desk.selected
        visible = desk.visible
        hadBuiltIn = desk.screens.contains { $0.panel.builtIn }
        rememberedSlots = try desk.layout.policy.banks.map { bank in
            guard let slot = desk.layout.remembered[bank.role], let number = Slot.number(slot)
            else { throw WMFailure.incomplete }
            return number
        }
        homes = try Self.records(desk, frames: frames).sorted { $0.alias < $1.alias }
        deferred = pending.isEmpty ? nil : pending.values.sorted { $0.alias < $1.alias }
        guard valid(for: login) else { throw WMFailure.incomplete }
    }

    static func records(_ desk: OwnerDesk, frames: [ManagedWindow: Rect],
                        only subset: Set<ManagedWindow>? = nil) throws -> [Home] {
        var rows: [Home] = []
        try desk.layout.forEachPlacement { place, _ in
            if let subset, !subset.contains(place.window) { return }
            let w = place.window
            guard let n = Slot.number(place.home), let observed = frames[w],
                  let pid = pid_t(exactly: w.process), let alias = UInt32(exactly: w.alias)
            else { throw WMFailure.incomplete }
            let preferred: Rect
            if place.floating {
                preferred = desk.floatFrames[w] ?? observed
            } else if let pixels = desk.layout.trees[place.home]?.bounds[w.id],
                      let screen = desk.screens.first(where: { $0.panel.id == place.display }) {
                preferred = screen.points(pixels)
            } else {
                preferred = observed
            }
            rows.append(Home(pid: pid, birth: w.birth, alias: alias, slot: n, floating: place.floating,
                             preferred: Box(preferred), observed: Box(observed),
                             parkedOn: Screen.parkingBounds(observed, on: desk.screens).map(Box.init)))
        }
        if let subset, rows.count != subset.count { throw WMFailure.incomplete }
        return rows
    }

    private func valid(for expected: UInt32) -> Bool {
        let banks = self.banks, slots = Set(banks.joined()), all = saved
        if let choices = rememberedSlots {
            guard choices.count == banks.count, zip(banks, choices).allSatisfy({ $0.contains($1) }),
                  Set(visible).isSubset(of: choices) else { return false }
        }
        return (2...3).contains(banks.count) && banks.allSatisfy { (1...10).contains($0.count) }
            && slots.count == banks.joined().count && slots.isSubset(of: 1...20)
            && version == 1 && login == expected && (1...banks.count).contains(visible.count)
            && visible.contains(selected) && visible.allSatisfy(slots.contains)
            && Set(visible.compactMap { n in banks.firstIndex { $0.contains(n) } }).count == visible.count
            && all.count <= OwnerDesk.limit && Set(all.map(\.alias)).count == all.count
            && all.allSatisfy { home in
                slots.contains(home.slot) && home.pid > 1 && home.birth > 0 && home.alias > 0
                    && home.observed.frame.valid && home.preferred.frame.valid
                    && (home.parkedOn.map { Screen.parked(home.observed.frame, at: $0.frame) } ?? true)
            }
    }

    package func page(screens: [Screen], banks: [[Int]]) throws
        -> (visible: [Int], selected: Int, remembered: [Int]) {
        // A regrouped profile keeps every slot in the same order, so each
        // parked home stays valid. Only the display that draws it changes.
        guard (1...banks.count).contains(screens.count), Array(banks.joined()) == Array(self.banks.joined())
        else { throw WMFailure.display }
        let prior = rememberedSlots ?? self.banks.map { bank in visible.first(where: bank.contains) ?? bank[0] }
        let choices = banks.map { bank in ([selected] + prior).first(where: bank.contains) ?? bank[0] }
        if screens.count == banks.count { return (choices, selected, choices) }
        if screens.count == 1 {
            // With a laptop and one external display the surviving role is
            // unambiguous. Never equate a recycled display number with a role.
            let laptop = visible.count > 1 && hadBuiltIn == true
            let external = laptop && visible.count == 2
                ? visible.first { !banks[0].contains($0) && choices.contains($0) } : nil
            let survivor = laptop && screens[0].panel.builtIn ? choices[0] : external ?? selected
            return ([survivor], survivor, choices)
        }
        // Three banks on two displays: the external shows the selection when it is an external bank.
        return ([choices[0], banks[0].contains(selected) ? choices[1] : selected], selected, choices)
    }

    package func resident(_ id: ManagedWindow, frame: Rect, screens: [Screen]) -> Resident? {
        saved.first { UInt64($0.alias) == id.alias }?.resident(id, frame: frame, screens: screens)
    }

    // An interrupted reveal can leave *all* tiles of a previously
    // parked split showing while the checkpoint still names an empty
    // workspace. Prove visibility only. Never assign homes, accept a
    // placement, replay the navigation, or infer anything from focus.
    func revealedSplit(in desk: OwnerDesk, observed: FrameSample) -> Int? {
        guard pendingCount == 0, homes.count == observed.frames.count, Set(visible) == Set(desk.visible),
              desk.selected == selected, visible.count == desk.screens.count,
              hadBuiltIn == desk.screens.contains(where: { $0.panel.builtIn }),
              banks == desk.layout.policy.banks.map({ $0.slots.compactMap(Slot.number) })
        else { return nil }
        let records = Dictionary(uniqueKeysWithValues: homes.map { (UInt64($0.alias), $0) })
        var showing: [DisplayID: Int] = [:]
        var candidate: Int?
        var tileCount = 0, exact = 0
        for (id, frame) in observed.frames {
            guard let home = records[id.alias], UInt64(home.pid) == id.process, home.birth == id.birth,
                  let placement = desk.layout.placed(id, in: Slot.id(home.slot)),
                  let panel = desk.screens.first(where: { $0.panel.id == placement.display })
            else { return nil }
            if Screen.parked(frame, on: desk.screens) { continue }
            if let prior = showing[panel.panel.id], prior != home.slot { return nil }
            showing[panel.panel.id] = home.slot
            if visible.contains(home.slot) { continue }
            guard candidate == nil || candidate == home.slot, !home.floating, !placement.floating,
                  let pixels = placement.frame, panel.points(pixels).matches(home.preferred.frame),
                  Screen.parked(home.observed.frame, on: desk.screens),
                  panel.work.intersection(frame) > 0,
                  desk.screens.allSatisfy({ $0.panel.id == panel.panel.id || frame.intersection($0.bounds) == 0 })
            else { return nil }
            // Each window must either be at its planned tile or retain
            // exactly its parked size at the requested tile origin.
            let goal = home.preferred.frame
            if frame.matches(goal) { exact += 1 }
            else if !frame.matches(home.observed.frame.offset(x: goal.x, y: goal.y)) { return nil }
            candidate = home.slot
            tileCount += 1
        }
        guard let candidate, tileCount >= 2, tileCount - exact <= 1,
              tileCount == homes.lazy.filter({ $0.slot == candidate }).count else { return nil }
        return candidate
    }

    // Aggregate causes only. Nothing in the worker receipt identifies
    // applications, windows or workspaces.
    package struct Gap: Codable, Equatable, Sendable {
        package enum Reason: String, Codable, CaseIterable, Sendable {
            case missing, suspended, process, staleIdentity, readback, unconfirmed, geometry, unsupported, timeout
        }
        let reason: Reason
        let count: Int

        package static func summary(_ reasons: [Reason]) -> [Gap] {
            let groups = Dictionary(grouping: reasons, by: { $0 })
            return Reason.allCases.compactMap { reason in
                groups[reason].map { Gap(reason: reason, count: $0.count) }
            }
        }
    }

    func matching(_ topology: DisplayCut, generation: inout UInt64) throws
        -> (matches: [(NativeWindow, Resident)], gaps: [Gap]) {
        let server = try ServerCut()
        let deadline = Clock.now + 850 * Clock.ms
        func check() throws {
            guard Clock.now < deadline else { throw TrialError.timeout }
        }
        var found: [(NativeWindow, Resident)] = []
        let records = saved
        var missed = Dictionary(uniqueKeysWithValues: records.map { ($0.alias, Gap.Reason.timeout) })
        for (pid, group) in Dictionary(grouping: records, by: \.pid).sorted(by: { $0.key < $1.key }) {
            guard Clock.now < deadline else { break }
            guard let life = try? Lifetime(pid) else {
                for home in group { missed[home.alias] = .process }
                continue
            }
            var ready: [(Home, ServerCut.Row)] = []
            for home in group {
                guard home.birth == life.birth else { missed[home.alias] = .staleIdentity; continue }
                guard let row = server.rows[home.alias] else { missed[home.alias] = .missing; continue }
                guard row.pid == life.pid else { missed[home.alias] = .staleIdentity; continue }
                guard row.onScreen, row.manageable else { missed[home.alias] = .suspended; continue }
                ready.append((home, row))
            }
            guard !ready.isEmpty else { continue }
            guard let handles = try? NativeWindow.windows(life, checking: check) else {
                if Clock.now < deadline {
                    for (home, _) in ready { missed[home.alias] = .readback }
                }
                continue
            }
            var collisions: [Rect: [UInt32: UInt64]] = [:]
            for (home, row) in ready {
                guard Clock.now < deadline else { break }
                generation += 1
                do {
                    let handle = try NativeWindow(row, server, topology.session, generation: generation,
                                                  life: life, handles: handles, checking: check)
                    try check()
                    let confirmed = home.confirmDisplacement(handle, row: row, screens: topology.screens, checking: check)
                    guard let entry = home.resident(handle.id, frame: row.frame, screens: topology.screens,
                                                    confirmed: confirmed) else {
                        missed[home.alias] = .geometry
                        continue
                    }
                    found.append((handle, entry))
                    missed[home.alias] = nil
                } catch WMFailure.ambiguous {
                    missed[home.alias] = .unconfirmed
                    guard home.observed.frame == row.frame else { continue }
                    collisions[row.frame, default: [:]][home.alias] = generation
                } catch WMFailure.unsupported {
                    missed[home.alias] = .unsupported
                } catch {
                    missed[home.alias] = Clock.now < deadline ? .readback : .timeout
                }
            }
            for (frame, ids) in collisions where ids.count > 1 {
                guard let cluster = Reattachment(Set(ids.keys), at: frame),
                      let windows = try? NativeWindow.reattach(cluster, generations: ids, in: topology.session,
                                                              server: server, life: life, handles: handles,
                                                              until: deadline) else { continue }
                let entries = windows.compactMap { resident($0.id, frame: frame, screens: topology.screens) }
                guard entries.count == ids.count else { continue }
                found.append(contentsOf: zip(windows, entries))
                for alias in ids.keys { missed[alias] = nil }
            }
        }
        return (found, Gap.summary(Array(missed.values)))
    }

    private static let limit = 128 * 1024
    package static func read(_ url: URL, login: UInt32) -> Self? {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var s = stat()
        guard fstat(fd, &s) == 0, s.st_uid == getuid(), s.st_nlink == 1, s.st_mode & S_IFMT == S_IFREG,
              s.st_mode & 0o7777 == 0o600, (1..<limit).contains(Int(s.st_size)) else { return nil }
        var bytes = [UInt8](repeating: 0, count: Int(s.st_size))
        guard Darwin.read(fd, &bytes, bytes.count) == bytes.count,
              let value = try? JSONDecoder().decode(Self.self, from: Data(bytes)), value.valid(for: login)
        else { return nil }
        return value
    }

    package func save(_ url: URL) throws {
        let data = try JSONEncoder().encode(self)
        guard data.count < Self.limit else { throw TrialError.capacity }
        let path = url.deletingLastPathComponent().appendingPathComponent(".wm-" + UUID().uuidString).path
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw TrialError.lease }
        defer { close(fd); unlink(path) }
        guard data.withUnsafeBytes({ Darwin.write(fd, $0.baseAddress!, data.count) }) == data.count,
              rename(path, url.path) == 0 else { throw TrialError.lease }
    }
}

// The AX lane publishes by value. One replaceable slot, one disk writer.
// Flush only on an orderly exit while the writer lock is still held.
package final class Checkpoints: Sendable {
    let login: UInt32
    let url: URL
    private let queue = DispatchQueue(label: "halcyon.wm.checkpoint", qos: .utility)
    private struct Slot {
        var latest: (OwnerDesk, FrameSample, [UInt32: NativeLedger.Home])?
        var scheduled = false
        var failed = false
    }
    private let state = Mutex(Slot())

    package init(login: UInt32, url: URL) {
        self.login = login
        self.url = url
    }

    convenience init() throws {
        var session: SecuritySessionId = 0
        var flags = SessionAttributeBits()
        guard SessionGetInfo(callerSecuritySession, &session, &flags) == errSecSuccess,
              flags.contains(.sessionHasGraphicAccess), !flags.contains(.sessionIsRemote)
        else { throw TrialError.unsafeSession }
        let folder = try URL(fileURLWithPath: RailEndpoint.path()).deletingLastPathComponent()
        self.init(login: session, url: folder.appendingPathComponent("halcyon-wm-v1.homes"))
    }

    package var failed: Bool { state.withLock { $0.failed } }

    package func submit(_ desk: OwnerDesk, _ observed: FrameSample, _ pending: [UInt32: NativeLedger.Home]) {
        let start = state.withLock { slot in
            slot.latest = (desk, observed, pending)
            if slot.scheduled { return false }
            slot.scheduled = true
            return true
        }
        if start { queue.async { self.drain() } }
    }

    private func drain() {
        while let (desk, observed, pending) = state.withLock({ slot in
            defer { slot.latest = nil }
            if slot.latest == nil { slot.scheduled = false }
            return slot.latest
        }) {
            do {
                try NativeLedger(desk, frames: observed.frames, login: login, pending: pending).save(url)
                state.withLock { $0.failed = false }
            } catch { state.withLock { $0.failed = true } }
        }
    }

    package func flush(holding holds: AdmissionHolds) {
        queue.sync {
            // Only a controlled handoff within the same guardian needs
            // this hint. Preserve only the last committed homes.
            // Never save a failed layout as observed.
            guard holds.count > 0 else { return }
            do {
                try NativeLedger.preserve(holds, at: url, login: login)
            } catch { state.withLock { $0.failed = true } }
        }
    }
}
