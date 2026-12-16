import AppKit
import DesktopCore
import DesktopProfile
import OwnerDesktop
import WindowPlanner

struct Prepared: Sendable {
    let joined: Int
    let visible: [Int]
    let selected: Int
    let displays: Int
    let ageMS: UInt64
}

// The table, WindowServer and AX have no common transaction. Bracket
// discovery with two independent cuts. Retain the original element refs
// across release and refuse ambiguity rather than rematching by title.
final class Inventory {
    let cut: ImportCut
    let displays: DisplayCut
    let residents: [UInt32: NativeWindow]
    let focused: ManagedWindow?
    let started: UInt64
    let front: Lifetime?
    var summary: Prepared {
        Prepared(joined: residents.count, visible: cut.visible, selected: cut.selected, displays: displays.screens.count,
                 ageMS: (started / 1_000 - min(started / 1_000, cut.tick)) / 1_000)
    }
    init(displays: DisplayCut) throws {
        // The one-time import format describes the historical owner topology.
        guard displays.banks == LayoutPolicy.ownerBanks.map({ $0.slots.compactMap(Slot.number) })
        else { throw TrialError.inventory }
        guard NativeWindow.trusted else { throw TrialError.access }
        started = clock_gettime_nsec_np(CLOCK_MONOTONIC)
        let end = Clock.now + 3 * Clock.second
        let server = try ServerCut()
        let table = try ImportCut(displays, server)
        let now = clock_gettime_nsec_np(CLOCK_REALTIME) / 1_000
        let age = started / 1_000 - min(started / 1_000, table.tick)
        let active = NSWorkspace.shared.frontmostApplication?.processIdentifier
        var found: [UInt32: NativeWindow] = [:]
        var counter: UInt64 = 0
        for pid in Set(table.claims.values.map(\.pid)).sorted() {
            guard Clock.now < end else { throw TrialError.timeout }
            let life = try Lifetime(pid)
            guard life.birth <= now, age <= now - life.birth else { throw TrialError.inventory }
            let handles = try NativeWindow.windows(life)
            for alias in table.claims.keys.sorted() where table.claims[alias]?.pid == pid {
                guard let row = server.rows[alias] else { throw TrialError.inventory }
                counter += 1
                let item = try NativeWindow(row, server, displays.session, generation: counter,
                                            life: life, handles: handles)
                // A visible background stream is a normal resident. Never
                // transfer the keyboard while the remote app is frontmost.
                if item.isStream && life.pid == active { throw TrialError.remoteInput }
                found[alias] = item
            }
        }
        let after = try ServerCut()
        guard table.sameHomes(as: try ImportCut(displays, after)), Clock.now < end,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == active else { throw TrialError.inventory }
        var selected: ManagedWindow?
        for item in found.values {
            guard try item.read(after).matches(item.initial) else { throw WMFailure.drift }
            if item.life.pid == active && item.ownsFocus() {
                guard table.claims[item.number]?.slot == table.selected, selected == nil else { throw WMFailure.focusChanged }
                selected = item.id
            }
        }
        try displays.validate()
        self.displays = displays
        cut = table
        residents = found
        focused = selected
        front = try active.map(Lifetime.init)
    }

    func proposed(_ server: ServerCut) throws -> OwnerDesk {
        let items = try residents.values.map { item -> Resident in
            guard let slot = cut.claims[item.number]?.slot else { throw TrialError.inventory }
            let rect = try item.read(server)
            if item.isStream, cut.claims.values.filter({ $0.slot == slot }).count != 1 { throw TrialError.sharedStream }
            return Resident(item.id, slot: slot, frame: rect, floating: ProfileSnapshot.installed?.profile.floats(item.bundle) == true)
        }
        return try OwnerDesk(session: displays.session, screens: displays.screens, visible: cut.visible,
                             selected: cut.selected, adopting: items, focused: focused, banks: displays.banks)
    }

    // A return check is a live observation. It grants no native authority.
    struct Comparison {
        let membership, visibility, selected: Bool
        let frames: Int
        let front, fresh: Bool
        var homes: Bool { membership && visibility && selected }
    }
    func compare(_ server: ServerCut) throws -> Comparison {
        let other = try ImportCut(displays, server)
        let matches = residents.values.reduce(0) { count, window in
            let frame = try? window.read(server)
            return count + (frame?.matches(window.initial, tolerance: 2) == true ? 1 : 0)
        }
        let frontSame = front?.current == true && NSWorkspace.shared.frontmostApplication?.processIdentifier == front?.pid
        return Comparison(membership: cut.claims == other.claims, visibility: cut.visible == other.visible,
                          selected: cut.selected == other.selected, frames: matches,
                          front: frontSame, fresh: other.tick > cut.tick)
    }
}
