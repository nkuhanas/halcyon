import Foundation
import OwnerDesktop
import WindowPlanner
import WindowSession

func checkFloatingOrder() throws {
    let ms: UInt64 = 1_000_000
    try checkWorkspaceLayers()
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
        func cut(_ rows: [ManagedWindow], intent: UInt64 = 2, pinned: Set<ManagedWindow> = []) -> FloatingOrder.Cut? {
            FloatingOrder.Cut(page, frontToBack: rows, focused: tile, intent: intent, elevated: pinned)
        }
        for bad in [[tile, first], [tile, second, second], [tile, first, r.d]] { check(cut(bad) == nil) }
        let reused = ManagedWindow(id: r.window(99).id, alias: second.alias,
                                   process: second.process, birth: second.birth + 1)
        check(cut([tile, first, reused]) == nil)
        check(FloatingOrder.Cut(page, frontToBack: [tile, first, second], focused: first, intent: 2) == nil)
        // A pinned float is already above. Only the ordinary one goes over the tile.
        check(cut([tile, first, second], pinned: [tile]) == nil && cut([tile, first, second], pinned: [first]) == nil)
        var mixed = FloatingOrder()
        check(mixed.next(cut([first, tile, second], pinned: [first])!, now: 400 * ms, input: 0) == .raise([second]))
        check(mixed.next(cut([first, second, tile], pinned: [first])!, now: 401 * ms, input: 0) == .idle)

        // Every covered order goes back with the owner's order of the floats, and never before
        // the last click or key has settled.
        for floats in [[first, second], [second, first]] {
            for index in 0...2 {
                var stack = FloatingOrder()
                var rows = floats
                rows.insert(tile, at: index)
                let before = cut(rows)!
                check(stack.next(before, now: 700 * ms, input: 600 * ms) == (index == 2 ? .idle : .wait(900 * ms)))
                check(stack.next(before, now: 900 * ms, input: 600 * ms) == (index == 2 ? .idle : .raise(floats.reversed())))
                for id in floats.reversed() {
                    rows.removeAll { $0 == id }
                    rows.insert(id, at: 0)
                }
                check(rows == floats + [tile] && cut(rows)!.settled)
            }
        }

        // A failed repair is not repeated until the owner acts or the focus changes.
        let covered = cut([tile, first, second])!
        var stack = FloatingOrder()
        check(stack.next(covered, now: 400 * ms, input: 0) == .raise([second, first]))
        stack.finished(covered, verified: false)
        check(stack.next(covered, now: 900 * ms, input: 0) == .idle && stack.summary?.unconfirmed == 1)
        check(stack.next(covered, now: 9_000 * ms, input: 8_000 * ms) == .idle)
        let acted = cut([tile, first, second], intent: 3)!
        check(stack.next(acted, now: 9_001 * ms, input: 8_000 * ms) == .raise([second, first]))
        stack.finished(acted, verified: true)
        check(stack.summary?.verified == 1 && stack.summary?.submitted == 2)

        // Clicking the tile again is always answered. An app that keeps raising itself is not.
        var clicks = FloatingOrder(), restless = FloatingOrder()
        for i in 1...20 {
            let at = UInt64(i) * 1_000 * ms
            check(clicks.next(covered, now: at, input: at - 400 * ms) == .raise([second, first]))
            clicks.finished(covered, verified: true)
            check(restless.next(covered, now: at, input: 100 * ms) == (i <= 3 ? .raise([second, first]) : .idle))
            if i <= 3 { restless.finished(covered, verified: true) }
        }

        // Only a tile beneath a float moves the keyboard quietly. Three misses in a row end it.
        check(stack.quiet(tile, in: page) && !stack.quiet(first, in: page))
        check(!stack.quiet(tile, in: nil) && !stack.quiet(r.d, in: page))
        for quietly in [false, false, true, false, false, false] {
            check(stack.quiet(tile, in: page))
            stack.took(tile, quietly: quietly)
        }
        check(!stack.quiet(tile, in: page) && stack.summary?.quiet == 1 && stack.summary?.raised == 5)
        if !folded {
            // The pointer can enter a page on the other display before it is selected.
            check(FloatingPage(r.desk, focusing: r.d) == nil && FloatingPage(r.desk, focusing: tile) == page)
        }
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
    print("PASS · workspace-local stacking, manual frames, repair after input settles, bounded refusal, quiet focus and masks")
}
private func checkWorkspaceLayers() throws {
    for folded in [true, false] {
        var r = try Rig(fold: folded)
        try r.finish(.acquire)
        let frame = Rect(70, 90, 820, 540), other = Rect(-1800, 70, 840, 610)
        let window = r.window(39)
        let launch = WorkspaceFloatOrigin(bounds: frame, birth: window.birth, desk: r.desk)!
        check(launch.destination(frame, birth: window.birth + 1, desk: r.desk) == nil)
        check(launch.destination(other, birth: window.birth, desk: r.desk) == nil)
        let secondary = WorkspaceFloatOrigin(bounds: other, birth: window.birth, desk: r.desk)
        check(secondary?.destination(other, birth: window.birth, desk: r.desk) == (folded ? nil : 11))
        for bounds in [Rect(-80, 64, 160, 150), Rect(-9999, 32, 400, 202), Rect(0, 0, 0, 0)] {
            check(WorkspaceFloatOrigin(bounds: bounds, birth: window.birth, desk: r.desk) == nil)
        }
        try r.key(.workspace(folded ? 18 : 2))
        let slot = launch.destination(frame, birth: window.birth, desk: r.desk)!
        check(slot == 1)
        let prior = r.desk.selection
        r.frames[window] = frame
        let joined = try r.finish(.arrived(window, slot, Placement(), floating: true))
        check(joined.attention == nil && joined.writes.allSatisfy { $0.window == window })
        check(r.desk.selection == prior && !r.desk.exposed(window))
        check(LayerReconciliation.wantsFloat(window, in: r.desk) == nil)
        try r.key(.workspace(1))
        check(r.desk.exposed(window) && r.frames[window] == frame)
        check(LayerReconciliation.wantsFloat(window, in: r.desk) == true)
        try r.key(.float, window)
        check(LayerReconciliation.wantsFloat(window, in: r.desk) == false)
        var layers = LayerReconciliation()
        let ms: UInt64 = 1_000_000
        func settle(_ now: UInt64, _ intent: UInt64 = 7) -> LayerReconciliation.Step {
            layers.step(window, expectedFloat: false, elevated: true, intent: intent, now: now * ms)
        }
        check(settle(0) == .request && settle(119) == .checkLater && settle(120) == .request)
        check(settle(240) == .held && settle(400, 8) == .request)
        check(layers.step(window, expectedFloat: false, elevated: false, intent: 8, now: 401 * ms) == .settled)
        check(settle(402, 8) == .request)
        layers.prune { $0 != window }
        check(settle(403, 8) == .request)
    }
    print("PASS · new float joins without focus, birth and panel fences, pin, unpin and bounded retry")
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
