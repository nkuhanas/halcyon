import DesktopProfile
import FileDefaults
import FileSession
import Foundation
import HalcyonAppearance
import UniformTypeIdentifiers

private func rejects(_ name: String, _ run: () throws -> Void) throws {
    do { try run() } catch { return }
    throw Failure(name)
}

enum Offline {
    static let marker = UUID()

    static func task() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("files-fixture-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try workspace()
        try routing()
        try targets(root)
        try palettes(root)
        try handlers()
        try require(FileDefaults.Viewer(preference: nil) == .system &&
                    FileDefaults.Viewer(preference: "com.apple.finder") == .system &&
                    FileDefaults.Viewer(preference: "io.halcyon.files") == .halcyon &&
                    FileDefaults.Viewer(preference: "org.other.app") == .other &&
                    FileDefaults.Viewer(preference: 2) == .other, "unknown viewer is never overwritten")
        try require(FileDefaults.allowed(.pdf) && FileDefaults.allowed(.png), "specific documents")
        for type in [UTType.item, .image, .audio, .data, .content, .folder, .package, .archive, .application,
                     .symbolicLink, .aliasFile, .executable, .shellScript, .url, .text] {
            try require(!FileDefaults.allowed(type), "broad or executable association")
        }
        try require(DesktopTerminal.browseHome(home: root, host: nil) == ["-e", DesktopTerminal.yazi, root.path],
                    "pre-install chord")
        let host = DesktopTerminal.filesBundle(home: root).appendingPathComponent("Contents/MacOS/halcyon-files")
        try require(DesktopTerminal.browseHome(home: root, host: host) == ["-e", host.path, "host", "home"],
                    "one literal host path and no extra shell")
        print("PASS · native document type guard, standalone Yazi and managed Caps+E")
    }

    static func handlers() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../profiles/handlers.example.json")
        let plan = try HandlerPlan.decode(Data(contentsOf: fixture))
        try require(plan.targets.map(\.target.name) == [".eml", "mailto:", ".png", ".jpg", ".webp"], "fixture targets")
        let one = #"{ "app": "com.example.one", "extensions": ["pdf"] }"#
        for (name, rows) in [("version", nil), ("unknown key", #"{ "app": "com.example.a", "types": ["public.png"] }"#),
                             ("shared extension", #"{ "app": "com.example.two", "extensions": ["pdf"] }"#),
                             ("same app twice", #"{ "app": "com.example.one", "schemes": ["mailto"] }"#),
                             ("browser scheme", #"{ "app": "com.example.b", "schemes": ["https"] }"#),
                             ("upper case", #"{ "app": "com.example.c", "extensions": ["PNG"] }"#),
                             ("dotted extension", #"{ "app": "com.example.c", "extensions": [".png"] }"#),
                             ("newline", #"{ "app": "com.example.c", "extensions": ["png\n"] }"#),
                             ("bundle", #"{ "app": "example", "extensions": ["png"] }"#),
                             ("empty", #"{ "app": "com.example.d", "extensions": [], "schemes": [] }"#)] {
            let version = rows == nil ? 2 : 1
            let json = #"{ "version": \#(version), "handlers": [\#(one)\#(rows.map { ", " + $0 } ?? "")] }"#
            try rejects("handler plan · " + name) { _ = try HandlerPlan.decode(Data(json.utf8)) }
        }
        _ = try HandlerPlan.decode(Data(#"{ "version": 1, "handlers": [\#(one)] }"#.utf8))
    }

    static func workspace() throws {
        let bridge = ProcessLife.loginEdge
        try require(bridge(302, 0, "/usr/bin/login", 301) == 301, "Ghostty login intermediary")
        try require(bridge(302, 0, "/tmp/login", 301) == nil && bridge(302, 0, "/bin/sh", 301) == nil &&
                    bridge(302, 501, "/usr/bin/login", 301) == nil && bridge(302, 0, "/usr/bin/login", 1) == nil &&
                    bridge(302, 0, "/usr/bin/login", 302) == nil, "no general cross-UID ancestry")
        let life = ProcessLife(pid: 803, birth: 20)
        let entry = ["pid": 803, "birth": 20, "alias": 9, "slot": 12]
        func cut(_ rows: [[String: Int]], selected: Int = 12, held: [[String: Int]] = [], login: Int = 42) throws -> WorkspaceCut {
            let record: [String: Any] = ["version": 1, "login": login, "visible": [1, 12],
                                          "selected": selected, "homes": rows, "deferred": held]
            return try WorkspaceCut.parse(JSONSerialization.data(withJSONObject: record), login: 42)
        }
        let live = try cut([entry])
        try require(live.match(life, visibleAliases: [9]) == 9, "second bank home")
        try require(live.match(ProcessLife(pid: 803, birth: 21), visibleAliases: [9]) == nil, "pid reuse")
        for ids: [UInt32] in [[], [88], [9, 10]] {
            try require(live.match(life, visibleAliases: ids) == nil, "missing, different or ambiguous visible ID")
        }
        try require(try cut([entry], selected: 1).match(life, visibleAliases: [9]) == nil, "other visible workspace")
        try require(try cut([entry], held: [entry]).match(life, visibleAliases: [9]) == nil, "deferred sibling")
        var parked = entry
        parked["alias"] = 14
        parked["slot"] = 17
        try require(try cut([entry, parked]).match(life, visibleAliases: [9]) == nil, "other tab in same process")
        try rejects("conflicting aliases") { _ = try cut([entry, entry]) }
        try rejects("wrong login") { _ = try cut([entry], login: 43) }
        try rejects("unselected") { _ = try cut([entry], selected: 2) }
        print("PASS · workspace, process birth, multiple windows, second bank, stale homes and login scope")
    }

    private static func tab(_ id: Int, _ path: String, _ selection: String = "", loaded: Bool = true) -> [String: Any] {
        ["cwd": path, "hover": path + "/1", "selected": selection, "count": 2, "row": 0, "loaded": loaded, "id": id]
    }

    private static func survey(_ tabs: [[String: Any]], index: Int = 1, idle: Bool = true,
                               receiver: UInt64 = 881, nonce: UUID = marker) throws -> YaziCut {
        let body: [String: Any] = ["tabs": tabs, "index": index, "receiver": "881", "marker": marker.uuidString,
                                    "idle": idle, "targetRow": 2, "palette": "ivory"]
        let inner = try JSONSerialization.data(withJSONObject: body)
        return try YaziCut.decode(JSONEncoder().encode(String(decoding: inner, as: UTF8.self)),
                                  receiver: receiver, marker: nonce)
    }

    static func routing() throws {
        let a = tab(209, "/A", "/A/1\0/A/2"), b = tab(713, "/B"), c = tab(905, "/C")
        let one = try survey([a, b])
        let chosen = FileRouting.decide
        try require(chosen(true, 1, one, "/A") == .existing && chosen(true, 1, one, "/B") == .tab,
                    "active exact parent or new tab, never pick an inactive tab by path")
        for count in [0, 2, 10] { try require(chosen(true, count, one, "/A") == .window, "ambiguous windows") }
        try require(chosen(false, 1, one, "/A") == .window && chosen(true, 1, nil, "/A") == .window, "opt out or no match")
        let busy = try survey([a], idle: false), loading = try survey([tab(1, "/A", loaded: false)])
        try require(chosen(true, 1, busy, "/A") == .window && chosen(true, 1, loading, "/A") == .window, "busy or loading")
        let full = try survey((1...9).map { tab($0, "/A") })
        try require(chosen(true, 1, full, "/C") == .window, "tab cap")
        try require(try survey([a, c, b], index: 2).addsOneTab(to: one, parent: "/C"), "one new tab")
        try require(try !survey([a, c, b], index: 2).addsOneTab(to: one, parent: "/D"), "wrong parent")
        try require(try !survey([tab(209, "/A"), c, b], index: 2).addsOneTab(to: one, parent: "/C"), "selection changed")
        try require(try !survey([a, b, c], index: 3).addsOneTab(to: one, parent: "/C"), "unexpected sibling order")
        try rejects("duplicate tabs") { _ = try survey([a, a]) }
        try rejects("invalid tab") { _ = try survey([a], index: 0) }
        try rejects("wrong receiver") { _ = try survey([a], receiver: 882) }
        try rejects("recycled receiver ID") { _ = try survey([a], nonce: UUID()) }
        try rejects("malformed selection") { _ = try survey([tab(1, "/A", "/A/1\0/A/1")]) }
        try rejects("missing fields") { _ = try YaziCut.decode(Data("{}".utf8), receiver: 881, marker: marker) }
        try rejects("overflow") { _ = try YaziCut.decode(Data(repeating: 32, count: 65_537), receiver: 881, marker: marker) }
        let literal = "\"\\\n$HOME, 凪 '; return false --"
        let query = try YaziClient.survey(literal)
        try require(!query.contains(literal) && !query.contains("$HOME") && !query.contains("return false --")
                    && query.contains("\\034\\092\\010\\036"), "filename is data only")
        try rejects("oversize input") { _ = try YaziClient.survey(String(repeating: "x", count: 513)) }
        print("PASS · idle reuse, tab insertion and unchanged decoys, bounded decoding, data-only name encoding")
    }

    static func targets(_ root: URL) throws {
        let directory = root.appendingPathComponent("A b, 凪")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let folder = try FileTarget(directory)
        let item = directory.appendingPathComponent("word $HOME #1, d'Art.txt")
        try Data("first".utf8).write(to: item)
        let direct = NSAppleEventDescriptor(fileURL: item)
        let batch = NSAppleEventDescriptor.list()
        try require(RevealEvent.urls(direct) == [item] && RevealEvent.urls(batch) == nil, "direct file event")
        batch.insert(direct, at: 1)
        try require(RevealEvent.urls(batch) == [item], "list file event")
        batch.insert(NSAppleEventDescriptor(string: "file:///tmp"), at: 2)
        try require(RevealEvent.urls(batch) == nil, "refuse a mixed batch without executing its prefix")
        let many = NSAppleEventDescriptor.list()
        for i in 1...9 { many.insert(direct, at: i) }
        try require(RevealEvent.urls(many) == nil, "bounded event")
        let file = try FileTarget(item, reveal: true)
        try require(folder.name == nil && file.name == item.lastPathComponent && file.current(), "literal file")
        try rejects("wrong kind") { _ = try FileTarget(item, reveal: false) }
        try rejects("network scheme") { _ = try FileTarget(URL(string: "https://example.invalid")!) }
        try rejects("remote file URL") { _ = try FileTarget(URL(string: "file://server/path")!) }
        try Data("second".utf8).write(to: item, options: .atomic)
        try require(!file.current() && folder.current(), "replacement file")
        try FileManager.default.removeItem(at: item)
        try rejects("missing document") { _ = try FileTarget(item, reveal: true) }
        try FileManager.default.moveItem(at: directory, to: root.appendingPathComponent("prior"))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        try require(!folder.current(), "replacement parent")
        print("PASS · canonical paths, Unicode, spaces, punctuation, object replacement and vanished targets")
    }

    static func palettes(_ home: URL) throws {
        let source = home.appendingPathComponent(".config/yazi")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let original = Data("standalone".utf8)
        let local = source.appendingPathComponent("theme.toml")
        try original.write(to: local)
        try original.write(to: source.appendingPathComponent("keymap.toml"))
        let a = YaziOverlay(home: home, profile: "one")
        let b = YaziOverlay(home: home, profile: "two")
        try require(a.root != b.root && FileDefaults.key("one") != FileDefaults.key("two"), "profile isolation")
        for theme in DesktopTheme.allCases {
            try require(try a.install(theme), "palette changed")
            try require(try !a.install(theme), "idempotent refresh")
            try require(try Data(contentsOf: a.root.appendingPathComponent("theme.toml")) == Data(YaziPalette.toml(theme).utf8),
                        "palette bytes")
        }
        try b.install(.ivory)
        try require(try Data(contentsOf: a.root.appendingPathComponent("keymap.toml")) == original, "existing keymap")
        let target = a.root.appendingPathComponent("theme.toml")
        try FileManager.default.removeItem(at: target)
        try FileManager.default.createSymbolicLink(at: target, withDestinationURL: local)
        try a.install(.storm)
        try require(try Data(contentsOf: local) == original, "no write through theme redirect")
        let conflict = b.root.appendingPathComponent("init.lua")
        try FileManager.default.removeItem(at: conflict)
        try original.write(to: conflict)
        try rejects("unowned file") { _ = try b.install(.storm) }
        try require(try Data(contentsOf: conflict) == original, "preserve unowned file")
        print("PASS · three theme overlays, two profiles, links, redirected theme and standalone fallback")
    }
}
