import Foundation
import HalcyonAppearance

extension Checks {
    // The delivery path is real. Preference bytes and the notification
    // channel are private to this run. Never write a login preference.
    private static func selection(_ base: URL, file: String = "choice", readOnly: Bool = false) -> ThemeSelection {
        let store = base.appendingPathComponent(file)
        guard let namespace = UUID(uuidString: base.lastPathComponent) else { preconditionFailure("missing private namespace") }
        return ThemeSelection(namespace: namespace, fallback: .storm, read: {
            try? String(contentsOf: store, encoding: .utf8)
        }, save: { value in
            guard !readOnly else { return false }
            do { try Data(value.utf8).write(to: store, options: .atomic); return true }
            catch { return false }
        })
    }

    private static func outline(_ directory: URL, _ profile: String = "fixture") -> OutlineSelection {
        let file = directory.appendingPathComponent(OutlineMode.key(profile: profile))
        let id = UUID(uuidString: directory.lastPathComponent)!
        return OutlineSelection(namespace: id, fallback: .standard, read: {
            try? String(contentsOf: file, encoding: .utf8)
        }, save: { value in
            do { try Data(value.utf8).write(to: file, options: .atomic); return true }
            catch { return false }
        })
    }

    static func sendChoices(_ identifier: String) throws {
        guard UUID(uuidString: identifier)?.uuidString == identifier else { throw Failure("theme fixture") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(identifier)
        let outlines = outline(root)
        for mode: OutlineMode in [.off, .on] {
            try expect(outlines.choose(mode), "failed to save outline")
            let receipt = root.appendingPathComponent(mode.rawValue)
            let until = Date(timeIntervalSinceNow: 3)
            while !FileManager.default.fileExists(atPath: receipt.path), Date() < until {
                Thread.sleep(forTimeInterval: 0.01)
            }
            try expect(FileManager.default.fileExists(atPath: receipt.path), "outline change undelivered")
        }
        let choices = selection(root)
        for item in [DesktopTheme.mocha, .ivory, .storm] {
            try expect(choices.choose(item) && choices.choose(item), "preference not committed")
            let receipt = root.appendingPathComponent(item.rawValue)
            let until = Date(timeIntervalSinceNow: 3)
            while !FileManager.default.fileExists(atPath: receipt.path), Date() < until {
                Thread.sleep(forTimeInterval: 0.01)
            }
            try expect(FileManager.default.fileExists(atPath: receipt.path), "appearance notification not delivered")
        }
    }

    static func themeDelivery() throws {
        let fm = FileManager.default
        let id = UUID().uuidString, root = fm.temporaryDirectory.appendingPathComponent(id)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        let listener = selection(root, readOnly: true)
        let second = selection(root, file: "unrelated")
        try expect(listener.current == .storm && !listener.choose(.mocha), "failed save changed palette")
        var unrelated = 0
        var delivered: [DesktopTheme] = []
        second.observe { _ in unrelated += 1 }
        listener.observe { next in
            delivered.append(next)
            try? Data().write(to: root.appendingPathComponent(next.rawValue))
        }
        defer { listener.stop(); second.stop() }
        let focus = outline(root)
        let other = outline(root, "fixture-b")
        try expect(focus.current == .on && other.current == .on, "absent preference must be on")
        var modes = [OutlineMode]()
        focus.observe { mode in
            modes.append(mode)
            if outline(root).current == mode {
                try? Data().write(to: root.appendingPathComponent(mode.rawValue))
            }
        }
        other.observe { _ in unrelated += 1 }
        defer { focus.stop(); other.stop() }
        let sender = Process()
        sender.executableURL = Bundle.main.executableURL
        sender.arguments = ["--theme-sender", id]
        try sender.run()
        let end = Date(timeIntervalSinceNow: 8)
        while sender.isRunning && Date() < end {
            _ = RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
        }
        if sender.isRunning { sender.terminate() }
        sender.waitUntilExit()
        try expect(sender.terminationStatus == 0 && delivered == [.mocha, .ivory, .storm], "theme did not follow another app")
        try expect(unrelated == 0 && second.current == .storm, "second profile changed")
        try expect(modes == [.off, .on] && other.current == .on && focus.current == .on,
                   "outline and theme crossed profiles")
        try expect(focus.choose(.off) && outline(root).current == .off && outline(root, "fixture-b").current == .on,
                   "per-profile preference retained")
        listener.stop()
        try expect(selection(root).choose(.mocha), "fixture save")
        listener.refresh()
        try expect(listener.current == .mocha && delivered.count == 3, "stale observer")
        try expect(selection(root).current == .mocha, "relaunch lost theme")
        try Data("unsupported".utf8).write(to: root.appendingPathComponent("choice"))
        listener.refresh()
        try expect(listener.current == .storm, "unknown preference")
        print("PASS · cross-process theme and focus outline delivery, both directions, independent profile, restart and refusal")
    }
}
