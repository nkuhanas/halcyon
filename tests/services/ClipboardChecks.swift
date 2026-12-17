import AppKit
import ClipboardServices
import SuiteLink
import SuiteModel

extension ServiceChecks {
    static func checkClipboard() throws {
        var history = ClipboardHistory()
        for i in 0..<80 { history.insert(.text("item \(i)"), at: UInt64(i)) }
        try check(history.previews.count == 24 && history.previews.first?.label == "item 79", "count bound")
        let before = history.previews[1].id
        history.insert(.text("item 78"), at: 81)
        try check(history.get(before, at: 81) == nil && history.previews.count == 24, "duplicate ID retired")
        let first = history.previews[0].id
        try check(history.forget(first) && !history.forget(first), "delete once")
        for i in 0..<30 { history.insert(.text(String(repeating: "e", count: 32_760) + String(i)), at: 82) }
        try check(history.bytes <= ClipboardHistory.budget && history.previews.count == 8, "memory bound")
        history.expire(at: 82 + ClipboardHistory.lifetime)
        try check(history.bytes == 0 && history.previews.isEmpty, "expiry at equality")
        history.insert(.text(String(repeating: "a", count: 32_769)), at: 100)
        try check(history.previews.isEmpty, "oversized entry refused")

        let paths = ["/tmp/space 1/folder/雪🌱.txt", "/tmp/space 1/folder/quote ' #?.txt", "/tmp/line\nbreak"]
        let input = Data((paths.joined(separator: "\0") + "\0").utf8)
        try check(Board.paths(input) == paths, "NUL path framing")
        for bad in [Data(), Data([0]), Data([0xff, 0]), Data("/missing".utf8), Data("relative\0".utf8),
                    Data("/x\0\0/y\0".utf8), Data("/x\0".utf8) + input + Data([0])] {
            try check(Board.paths(bad) == nil, "invalid frame")
        }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let stamp = board.changeCount
        guard let published = Board.publish(.files(paths), to: board, local: false) else {
            throw ServiceFailure(reason: "private write (\(stamp) → \(board.changeCount))")
        }
        try check(Board.read(board, change: published) == .files(paths), "native file URLs")
        try check(board.string(forType: .string) == paths.joined(separator: "\n"), "path fallback")
        let asURLs = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        try check(asURLs?.map(\.path) == paths, "AppKit consumer")
        let ticket = FileTicket(change: published, paths: paths, now: 1)
        try check(!ticket.valid(change: published, at: ticket.expires), "private ticket expiration")
        let text = Clip.text("Unicode \u{03bc} · text\nLine two")
        guard let replaced = Board.publish(text, to: board, local: true) else { throw ServiceFailure(reason: "text") }
        try check(Board.read(board, change: replaced) == text && Board.read(board, change: published) == nil, "stale")
        try check(!ticket.valid(change: replaced, at: 10), "replaced")
        for key in ClipboardHistory.excluded {
            try check(!Board.safe([.string, .init(key)]), "type guard")
            if key == "Pasteboard generator type" { continue } // Legacy name rejected on write by AppKit
            let hidden = NSPasteboardItem()
            hidden.setString("fixture", forType: .string)
            hidden.setString("1", forType: .init(key))
            board.clearContents()
            try check(board.writeObjects([hidden]), "fixture write")
            try check(Board.read(board, change: board.changeCount) == nil, "excluded type")
        }
        print("PASS · private pasteboard, native file group, UTF-8, text fallback, exclusions, TTL, bounded history")
    }
}

extension ServiceChecks {
    static func checkShelf() throws {
        var shelf = Shelf()
        shelf.reset(.active, change: 91)
        let ticket = shelf.epoch
        let now: UInt64 = 1
        let secret = Clip.text("in-memory fixture")
        shelf.receive(epoch: ticket, permitted: true, change: 91, value: secret, now: now)
        try check(shelf.history.count == 0, "never import the prior clipboard")
        shelf.receive(epoch: ticket, permitted: true, change: 92, value: secret, now: now)
        let status = shelf.snapshot(details: false, now: now)
        let detail = shelf.snapshot(details: true, now: now)
        let bytes = try JSONEncoder().encode(status)
        try check(status.count == 1 && status.recent.isEmpty && !String(decoding: bytes, as: UTF8.self).contains("fixture"),
                  "payload-free status")
        try check(detail.recent.count == 1 && shelf.recall(detail.recent[0].id, now: now) == secret, "UI retrieval")
        try check(!shelf.clear(generation: 0, through: 93), "stale clear")
        try check(shelf.clear(generation: detail.generation, through: 93), "current clear")
        shelf.receive(epoch: ticket, permitted: true, change: 93, value: secret, now: 2)
        try check(shelf.history.count == 0 && shelf.recall(detail.recent[0].id, now: 2) == nil, "late delivery")
        shelf.receive(epoch: shelf.epoch, permitted: true, change: 93, value: secret, now: 2)
        try check(shelf.history.count == 0, "cleared board cannot be imported again on the next poll")
        shelf.receive(epoch: shelf.epoch, permitted: true, change: 94, value: secret, now: 2)
        try check(shelf.history.count == 1, "a new copy after clear remains eligible")
        shelf.receive(epoch: shelf.epoch, permitted: false, change: 95, value: nil, now: 3)
        try check(shelf.history.count == 0 && shelf.mode == .restricted, "permission lost")
        for pauseFirst in [false, true] {
            shelf.reset(.active, change: 99)
            let previous = shelf.epoch
            shelf.receive(epoch: previous, permitted: true, change: 100, value: secret, now: 4)
            if pauseFirst {
                shelf.suspend(keepingConsent: true)
                shelf.suspend(keepingConsent: true)
                try check(shelf.mode == .paused && shelf.history.count == 0, "sleep and lock in the same profile")
            }
            shelf.suspend(keepingConsent: false)
            shelf.suspend(keepingConsent: true)
            shelf.receive(epoch: previous, permitted: true, change: 101, value: secret, now: 5)
            try check(shelf.mode == .off && shelf.history.count == 0 && shelf.last == nil,
                      "a new profile cannot inherit recording consent after wake")
        }
        for mode in [ClipboardReading.Mode.off, .paused, .requesting] {
            shelf.reset(mode)
            shelf.receive(epoch: shelf.epoch, permitted: true, change: 96, value: secret, now: 3)
            try check(shelf.history.count == 0, "inactive collector")
        }
        let paths = ["/tmp/group/a", "/tmp/group/b"]
        guard let files = PanelFiles(paths) else { throw ServiceFailure(reason: "valid files") }
        try check(files.destination == "/tmp/group" && files.exact(paths.reversed()), "exact group")
        try check(!files.exact([paths[0], paths[0]]) && files.indices(in: [paths[0], nil, paths[1]]) == [0,2],
                  "exact rows")
        try check(files.indices(in: ["/tmp/decoy/a", paths[1]]) == nil &&
                  files.indices(in: [paths[1], paths[1], paths[0]]) == nil, "decoy and duplicate")
        try check(PanelFiles([paths[1], "/tmp/a"]) == nil && PanelFiles(["/tmp/foo\nbar"]) == nil,
                  "mixed directories and control characters")
        try check(PanelFiles([paths[0]])?.destination == paths[0], "single destination")
        print("PASS · opt-in, private status, clear during polling, profile change, lock, late delivery, denied access, exact picker selection")
    }
}
