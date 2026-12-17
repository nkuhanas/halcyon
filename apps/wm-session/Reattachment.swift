import ApplicationServices
import Darwin
import OwnerDesktop
import WindowPlanner

/// A failed split can resize a surviving sibling before the newcomer
/// disappears. The last committed frame no longer corroborates that sibling.
/// Only a saved home, a fresh public join and two exact, live AX number
/// checks may replace that evidence. This proof is never persisted.
package struct ChangedFrame {
    let id: ManagedWindow
    let frame: Rect

    package init?(_ id: ManagedWindow, frame: Rect, first: UInt32?, second: UInt32?,
                  repeated: Rect, sameElement: Bool) {
        guard let first, first != 0, first == second, UInt64(first) == id.alias,
              sameElement, frame.valid, frame == repeated else { return nil }
        self.id = id
        self.frame = frame
    }

    static func confirm(_ window: NativeWindow, row: ServerCut.Row, checking: () throws -> Void) throws -> Self? {
        try checking()
        guard row.frame == window.initial, ElementNumber.read(window.element) == row.alias else { return nil }
        let handles = try NativeWindow.windows(window.life, checking: checking)
        try checking()
        let server = try ServerCut()
        guard server.rows[row.alias] == row else { return nil }
        let again = try NativeWindow(row, server, window.id.id.session, generation: window.id.id.generation,
                                     life: window.life, handles: handles, checking: checking)
        try checking()
        let number = ElementNumber.read(again.element)
        try checking()
        guard window.life.current, window.id == again.id else { return nil }
        return Self(window.id, frame: row.frame, first: row.alias, second: number, repeated: again.initial,
                    sameElement: CFEqual(window.element, again.element))
    }
}

/// Only a restart can supply this set. Every member was identified in the
/// same login and process birth, has the same saved and observed frame,
/// and failed the ordinary public join. Reject the entire group on a tie,
/// missing sibling, extra candidate, rounded near match or changing cut.
package struct Reattachment {
    let frame: Rect
    let aliases: Set<UInt32>

    package init?(_ aliases: Set<UInt32>, at frame: Rect) {
        guard frame.valid, !aliases.contains(0), (2...OwnerDesk.limit).contains(aliases.count) else { return nil }
        self.frame = frame
        self.aliases = aliases
    }

    package func match(rows: [UInt32: Rect], handles: [Rect],
                       number: (Int) -> UInt32?) -> [UInt32: Int]? {
        guard handles.count <= OwnerDesk.limit else { return nil }
        let candidates = handles.indices.filter { handles[$0].matches(frame) }
        let near = rows.filter { $0.value.matches(frame) }
        guard Set(near.keys) == aliases, near.values.allSatisfy({ $0 == frame }),
              candidates.count == aliases.count, candidates.allSatisfy({ handles[$0] == frame }) else { return nil }
        var result: [UInt32: Int] = [:]
        for index in candidates {
            guard let id = number(index), aliases.contains(id),
                  result.updateValue(index, forKey: id) == nil else { return nil }
        }
        return result
    }

    package func stable(_ first: [UInt32: Int], _ second: [UInt32: Int],
                        same: (Int, Int) -> Bool) -> Bool {
        guard first.count == aliases.count, second.count == aliases.count else { return false }
        return aliases.allSatisfy { id in
            guard let a = first[id], let b = second[id] else { return false }
            return same(a, b)
        }
    }

    func identify(_ handles: [(AXUIElement, Rect)], in server: ServerCut, owner: Lifetime,
                  until deadline: UInt64) throws -> [UInt32: Int] {
        guard owner.current, Clock.now < deadline, let rows = server.byPID[owner.pid] else {
            throw WMFailure.stale
        }
        let candidates = Dictionary(uniqueKeysWithValues: rows.compactMap {
            $0.onScreen && $0.manageable ? ($0.alias, $0.frame) : nil
        })
        guard let matches = match(rows: candidates, handles: handles.map(\.1), number: { index in
            guard Clock.now < deadline else { return nil }
            return ElementNumber.read(handles[index].0)
        }) else { throw WMFailure.ambiguous }
        return matches
    }
}

// A new arrival has no saved home. Even when another AX window is not
// readable we can ask for this exact number on each overlapping handle.
// Refuse rounded targets, duplicate numbers or an ambiguous private read.
package struct NewWindowNumber {
    let alias: UInt32
    let frame: Rect

    package init?(_ alias: UInt32, frame: Rect) {
        guard alias != 0, frame.valid else { return nil }
        self.alias = alias
        self.frame = frame
    }

    package func index(_ frames: [Rect], number: (Int) throws -> UInt32?) rethrows -> Int? {
        guard frames.count <= OwnerDesk.limit else { return nil }
        var found: Int?
        var seen = Set<UInt32>()
        for index in frames.indices where frames[index].matches(frame) {
            guard let value = try number(index), value != 0, seen.insert(value).inserted else { return nil }
            if value == alias, frames[index] == frame { found = index }
        }
        return found
    }

    package func confirms(_ first: Int?, _ next: Int?, same: (Int, Int) -> Bool) -> Bool {
        guard let first, let next else { return false }
        return same(first, next)
    }

    func identify(_ handles: [(AXUIElement, Rect)], checking: () throws -> Void) throws -> Int {
        guard let result = try index(handles.map(\.1), number: { index in
            try checking()
            return ElementNumber.read(handles[index].0)
        }) else { throw WMFailure.ambiguous }
        return result
    }
}

// Private, read-only, optional. Resolve from the loaded frameworks only.
// Never use a WindowServer number as a substitute for a valid AX element.
private enum ElementNumber {
    private typealias Read = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    private static let lookup: Read? = {
        guard let process = dlopen(nil, RTLD_LAZY | RTLD_LOCAL) else { return nil }
        defer { dlclose(process) }
        guard let symbol = dlsym(process, "_AXUIElementGetWindow") else { return nil }
        return unsafeBitCast(symbol, to: Read.self)
    }()

    static func read(_ handle: AXUIElement) -> UInt32? {
        var result: CGWindowID = 0
        guard let lookup, lookup(handle, &result) == .success, result != 0 else { return nil }
        return result
    }
}
