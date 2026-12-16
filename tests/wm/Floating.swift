import Foundation
import OwnerDesktop
import WindowPlanner
import WindowSession

func checkFloatingOrder() throws {
    let ms: UInt64 = 1_000_000
    for folded in [false, true] {
        var r = try Rig(fold: folded)
        try r.finish(.acquire)
        check(FloatingPage(r.desk) == nil)
        let tile = r.a, first = r.b, second = r.window(12)
        try r.key(.float, first)
        let moved = Rect(132, 140, 611, 338), resized = Rect(330, 331, 400, 560)
        r.frames[first] = moved
        r.frames[second] = resized
        try r.finish(.arrived(second, 1, Placement(), floating: true))
        let notice = try r.finish(.noticed(tile))
        check(notice.writes.isEmpty && notice.attention == nil)
        guard let page = FloatingPage(r.desk) else { fatalError("missing native layer") }
        check(page.floats == [first, second] && page.members == [first, second, tile])
        func cut(_ rows: [ManagedWindow], activation: UInt64 = 1, intent: UInt64 = 2) -> FloatingOrder.Cut {
            FloatingOrder.Cut(page, frontToBack: rows, focused: tile, activation: activation, intent: intent)!
        }
        for bad in [[tile, first], [tile, second, second], [tile, first, r.d]] {
            check(FloatingOrder.Cut(page, frontToBack: bad, focused: tile, activation: 1, intent: 2) == nil)
        }
        let reused = ManagedWindow(id: r.window(99).id, alias: second.alias,
                                   process: second.process, birth: second.birth + 1)
        check(FloatingOrder.Cut(page, frontToBack: [tile, first, reused], focused: tile, activation: 1, intent: 2) == nil)
        check(FloatingOrder.Cut(page, frontToBack: [tile, first, second], focused: first, activation: 1, intent: 2) == nil)
        for floats in [[first, second], [second, first]] {
            for index in 0...2 {
                var stack = FloatingOrder()
                var rows = floats
                rows.insert(tile, at: index)
                let before = r.frames
                let expected = index == 2 ? 0 : 2
                for i in 0..<expected {
                    let start = UInt64(i) * 30 * ms
                    let input = cut(rows)
                    let target = floats[1 - i]
                    check(stack.next(input, now: start) == .raise(target))
                    stack.submitted(target, from: input, now: start)
                    check(stack.next(input, now: start + 12 * ms) == .observe)
                    rows.removeAll { $0 == target }
                    rows.insert(target, at: 0)
                }
                check(stack.next(cut(rows), now: 70 * ms) == .idle)
                check(rows == floats + [tile] && stack.summary?.verified ?? 0 == expected)
                check(r.frames == before && r.desk.selection == tile)
            }
        }
        var stack = FloatingOrder()
        let original = cut([tile, first, second])
        check(stack.next(original, now: 0) == .raise(second))
        stack.submitted(second, from: original, now: 0)
        check(stack.next(original, now: 100 * ms) == .idle)
        check(stack.next(original, now: 900 * ms) == .idle && stack.summary?.unconfirmed == 1)
        let pressed = cut([tile, first, second], intent: 3)
        check(stack.next(pressed, now: 901 * ms) == .raise(second))
        stack.submitted(second, from: pressed, now: 901 * ms)
        let changed = cut([second, tile, first], activation: 2, intent: 3)
        check(stack.next(changed, now: 925 * ms) == .observe && stack.summary?.unconfirmed == 2)
        let receipt = Progress.sample(WriterReceipt(writes: 0, frames: 1, floating: stack.summary))
        check(try JSONDecoder().decode(Progress.self, from: Wire.encode(receipt)) == receipt)

        let sink = Simulation()
        sink.sequence = r.seq + 1
        sink.frames = r.frames
        let tx = Transactions(r.desk, sink)
        var reads = 0
        sink.onRead = { [unowned sink] _ in
            reads += 1
            if reads == 2 { sink.frames[first] = Rect(42, 84, 700, 440) }
        }
        check(try !tx.notice(first, current: { true }))
        check(tx.desk.selection == tile && !tx.uncertain && sink.submitted == 0)
        check(try tx.notice(first, current: { true }))
        check(tx.desk.selection == first && sink.submitted == 0)
        try r.key(.workspace(folded ? 18 : 2))
        check(FloatingPage(r.desk) == nil && !r.desk.exposed(first) && !r.desk.exposed(second))
        check(Screen.parked(r.frames[first]!, on: r.screens) && Screen.parked(r.frames[second]!, on: r.screens))
        try r.key(.workspace(1))
        check(r.frames[first] == moved && r.frames[second] == resized)
        check(FloatingPage(r.desk)?.members == page.members)
        for action in [Command.fullscreen, .solo] {
            try r.key(action, tile)
            check(FloatingPage(r.desk) == nil && !r.desk.exposed(first))
            try r.key(action, tile)
            check(r.frames[first] == moved && r.frames[second] == resized)
        }
        try r.key(.float, first)
        check(FloatingPage(r.desk)?.floats == [second])
        r.frames[second] = nil
        try r.finish(.gone(second))
        check(FloatingPage(r.desk) == nil)
    }
    try checkFloatTransfer()
    print("PASS · workspace-local stacking, manual frames, 12 native orders, revocation, bounded refusal and masks")
}
private func checkFloatTransfer() throws {
    for fold in [true, false] {
        var r = try Rig(fold: fold)
        try r.finish(.acquire)
        let window = r.b
        try r.key(.float, window)
        let manual = Rect(132, 140, 611, 338)
        r.frames[window] = manual

        // A send can be the first observation of a native resize. The
        // planner's old tile and the parking corner are both stale here.
        try r.key(.send(2), window)
        check(r.desk.home(window) == Slot.id(2) && !r.desk.exposed(window))
        check(Screen.parked(r.frames[window]!, on: r.screens))
        try r.key(.workspace(2))
        check(r.frames[window] == manual && FloatingPage(r.desk)?.floats == [window])
        try r.key(.send(11), window)
        check(r.desk.home(window) == Slot.id(11) && r.desk.exposed(window) == !fold)
        try r.key(.workspace(11))
        let translated = fold ? manual : Rect(-1788, 40, 611, 338)
        check(r.frames[window] == translated && FloatingPage(r.desk)?.floats == [window])
        try r.key(.workspace(20))
        check(Screen.parked(r.frames[window]!, on: r.screens))
        try r.key(.workspace(11))
        check(r.frames[window] == translated)

        // A same-panel transfer keeps a partially exposed frame. Moving
        // from the larger panel clamps only the offset on the smaller one.
        r.frames[window] = fold ? Rect(-20, 50, 560, 301) : Rect(-580, 693, 560, 301)
        try r.key(.send(1), window)
        try r.key(.workspace(1))
        let returned = fold ? Rect(-20, 50, 560, 301) : Rect(941, 739, 560, 301)
        check(r.frames[window] == returned && FloatingPage(r.desk)?.floats == [window])
        try r.key(.float, window)
        check(FloatingPage(r.desk) == nil && r.frames[window] != returned)
    }
    print("PASS · native float sends, same-panel offset, scale changes, negative origin and smaller work area")
}
