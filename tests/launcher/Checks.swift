import Darwin
import Foundation
import LauncherCore

struct Failure: Error {
    let check: String
    init(_ message: String) { check = message }
}

func require(_ check: @autoclosure () throws -> Bool, _ message: String) throws {
    if try !check() { throw Failure(message) }
}

@main struct Checks {
    static func main() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("launcher-fixture-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            guard CommandLine.arguments.count == 1 else { throw Failure("unknown qualification mode") }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            try query()
            try matcher()
            try calculator()
            try history(root)
            try terminal(root)
            try catalog(root)
        } catch let error as Failure {
            print("Launcher checks failed · \(error.check)")
            exit(1)
        } catch {
            print("Launcher checks failed · \(type(of: error))")
            exit(1)
        }
    }

    static func query() throws {
        for (raw, windows, scope, text) in [(">foo", false, LauncherScope.clipboard, "foo"), ("  ! git log ", false, .terminal, "git log"),
                                            (":theme", false, .actions, "theme"), ("@ site", false, .scopes, "site"), ("@x", true, .windows, "@x"), ("firefox", false, .apps, "firefox"),
                                            ("", false, .apps, ""), ("> ", false, .clipboard, ""),
                                            (" >x ", true, .windows, ">x"), ("a>b", false, .apps, "a>b")] {
            try require(LauncherQuery.parse(raw, windowsOnly: windows) == LauncherQuery(scope, text), "query \(raw)")
        }
        // Launch or go there: none launches, one goes, several drill down; Shift+Enter launches anyway.
        try require(Arrival(windows: 0, anyway: false) == .launch && Arrival(windows: 1, anyway: false) == .go
                    && Arrival(windows: 3, anyway: false) == .choose && Arrival(windows: 1, anyway: true) == .launch
                    && Arrival(windows: 3, anyway: true) == .launch, "arrival")
        try require(workspaceLabel([7, 3, 7]) == "3 · 7" && workspaceLabel([]) == "", "workspace label")
        print("PASS · prefixes select clipboard, terminal, actions and scopes. Cmd+Tab ignores them")
    }

    static func matcher() throws {
        let chain = [("studio", "Studio"), ("stu", "Studio"), ("stu", "Visual Studio"), ("stu", "Pastures"), ("stu", "Saturn")]
        let scores = try chain.map { pair in
            guard let score = Matcher.score(pair.0, pair.1) else { throw Failure("match \(pair)") }
            return score
        }
        try require(zip(scores, scores.dropFirst()).allSatisfy { $0 > $1 }, "exact, prefix, word start, contiguous, scattered")
        try require(Matcher.score("", "Anything") == 0 && Matcher.score("cafe", "Café") == 10_000
                    && Matcher.score("ZOOM", "zoom.us") ?? 0 > 7_000, "empty, diacritics and case")
        try require(Matcher.score("xyz", "Safari") == nil && Matcher.score("ab", "ba") == nil
                    && Matcher.score("longer", "long") == nil, "no match")
        try require((Matcher.score("vsc", "Visual Studio Code") ?? 0) > (Matcher.score("vsc", "Visual Scripting") ?? 0),
                    "initials beat a scattered decoy")
        try require((Matcher.score("cc", "CamelCase") ?? 0) >= 6_000 - 1_999, "camel case word starts")
        let ranked = Matcher.rank(["Visual Scripting", "Safari", "Visual Studio Code"], query: "vsc", key: { $0 }, boost: { _ in 0 })
        try require(ranked == ["Visual Studio Code", "Visual Scripting"], "rank filters and orders")
        try require(Matcher.rank(["Alpha Two", "Alpha One"], query: "alpha", key: { $0 }, boost: { _ in 0 }) == ["Alpha Two", "Alpha One"],
                    "ties keep input order")
        try require(Matcher.rank(["Alpha Two", "Alpha One"], query: "alpha", key: { $0 }, boost: { $0 == "Alpha One" ? 5 : 0 })
                    == ["Alpha One", "Alpha Two"], "history boost")
        print("PASS · matcher tiers, initials, diacritics and stable boosted ranking")
    }

    static func calculator() throws {
        let values: [(String, Double)] = [("1+2*3", 7), ("2^3^2", 512), ("-(2)^2", -4), ("-2^2", -4), ("10%3", 1),
                                          ("sqrt(16)", 4), ("ln(e)", 1), ("6×7", 42), ("8÷2", 4), ("3−1", 2),
                                          ("2^-1", 0.5), ("log(1000)", 3), ("sin(0)", 0), ("(1+2)*(3+4)", 21),
                                          (" 1 + 1 ", 2), ("PI*2", 2 * Double.pi), ("((((((((((1))))))))))+1", 2)]
        for (text, expected) in values {
            guard let value = Calculator.evaluate(text), abs(value - expected) < 1e-9 else { throw Failure("evaluate \(text)") }
        }
        let deep = String(repeating: "(", count: 100) + "1" + String(repeating: ")", count: 100) + "+1"
        let long = String(repeating: "1+", count: 150) + "1"
        for text in ["42", "pi", "e", "-5", "(5)", "1/0", "5%0", "2+", "abc", "abc(2)", "sqrt(-1)", "log(0)", "1.2.3+1",
                     "2 3+1", "2(3)", "sqrt 4", "1e5+1", "$1+1", "", deep, long] {
            try require(Calculator.evaluate(text) == nil, "refuse \(text.prefix(24))")
        }
        let formats: [(Double, String)] = [(0, "0"), (-0.0, "0"), (0.5, "0.5"), (1.0 / 3, "0.333333333333"), (7, "7"), (-2, "-2"),
                                           (123_456_789_012, "123456789012"), (1e14, "100000000000000"),
                                           (123_456_789_012_345, "123456789012000"), (1e15, "1e+15"), (2.5e20, "2.5e+20"),
                                           (1e-6, "0.000001"), (1e-7, "1e-07"), (2 * Double.pi, "6.28318530718"),
                                           (-1e-13, "-1e-13"), (9.9999999999999, "10")]
        for (value, expected) in formats {
            try require(Calculator.format(value) == expected, "format \(value) → \(Calculator.format(value))")
        }
        print("PASS · calculator precedence, functions, refusals and formatting")
    }

    static func history(_ root: URL) throws {
        let folder = root.appendingPathComponent("Launcher")
        let file = folder.appendingPathComponent("one.json")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var log = LauncherHistory(file: file)
        log.load()
        try require(log.boost("app:com.example.one", now: now) == 0, "empty history")
        try log.record("app:com.example.one", now: now)
        let once = log.boost("app:com.example.one", now: now)
        try log.record("app:com.example.one", now: now)
        let twice = log.boost("app:com.example.one", now: now)
        try require(once > 0 && twice > once, "frequency")
        try require(abs(log.boost("app:com.example.one", now: now.addingTimeInterval(7 * 86_400)) - twice / 2) < 1e-9, "weekly decay")
        var info = stat()
        try require(stat(file.path, &info) == 0 && info.st_mode & 0o777 == 0o600 && stat(folder.path, &info) == 0
                    && info.st_mode & 0o777 == 0o700, "private modes")
        for key in ["window:1", "app:", "app:has space", "action:" + String(repeating: "a", count: 129), "app:com.x\n"] {
            try log.record(key, now: now)
            try require(log.boost(key, now: now) == 0, "invalid key \(key.prefix(12))")
        }
        var reread = LauncherHistory(file: file)
        reread.load()
        try require(reread.boost("app:com.example.one", now: now) == twice, "persisted")
        for i in 0..<300 { try reread.record("action:item.\(i)", now: now.addingTimeInterval(Double(i))) }
        let document = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        try require((document?["entries"] as? [String: Any])?.count == 256 && document?["version"] as? Int == 1, "256 entries")
        try require(String(decoding: try Data(contentsOf: file), as: UTF8.self).allSatisfy { $0 != "\n" }, "keys, counts and times only")

        try Data("not json".utf8).write(to: file)
        try require(chmod(file.path, 0o600) == 0, "chmod")
        var corrupt = LauncherHistory(file: file)
        corrupt.load()
        try require(corrupt.boost("app:com.example.one", now: now) == 0, "corrupt reads empty")
        try require(chmod(file.path, 0o644) == 0, "chmod")
        var exposed = LauncherHistory(file: file)
        exposed.load()
        try require(exposed.boost("action:item.299", now: now) == 0, "exposed file ignored")
        try require((try? exposed.record("app:com.example.two", now: now)) == nil, "exposed file refused")
        try FileManager.default.removeItem(at: file)
        let elsewhere = root.appendingPathComponent("elsewhere.json")
        try Data("{}".utf8).write(to: elsewhere)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: elsewhere)
        var linked = LauncherHistory(file: file)
        try require((try? linked.record("app:com.example.two", now: now)) == nil, "symlinked file refused")
        let aliased = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: aliased, withDestinationURL: folder)
        var viaLink = LauncherHistory(file: aliased.appendingPathComponent("two.json"))
        try require((try? viaLink.record("app:com.example.two", now: now)) == nil, "symlinked folder refused")
        print("PASS · private frecency history, decay, 256-entry cap and unsafe files refused")
    }

    static func terminal(_ root: URL) throws {
        var data = Data()
        // atuin prints oldest first. The parser returns newest first.
        for record in ["/old\tls -la", "/a\tgit commit -m \"a\tb\"", "nodir", "/x\t", "/b\techo 1\necho 2", "/new\tls -la"] {
            data.append(Data(record.utf8))
            data.append(0)
        }
        data.append(contentsOf: [0x2F, 0x09, 0xFF, 0xFE, 0x00])
        try require(TerminalHistory.parse(data) == [TerminalHistory.Entry(command: "ls -la", directory: "/new"),
                                                    .init(command: "echo 1\necho 2", directory: "/b"),
                                                    .init(command: "git commit -m \"a\tb\"", directory: "/a")], "parse")
        let many = Data((0..<2500).map { "/d\tcmd \($0)" }.joined(separator: "\0").utf8)
        let parsed = TerminalHistory.parse(many)
        try require(parsed.count == 2000 && parsed.first?.command == "cmd 2499", "cap keeps the newest")
        try require(TerminalHistory.arguments == ["search", "--limit", "2000", "--format", "{directory}\t{command}", "--print0", ""],
                    "arguments")
        let home = root.appendingPathComponent("home")
        try require(TerminalHistory.candidates(home: home).map(\.path) == ["/opt/homebrew/bin/atuin", "/usr/local/bin/atuin",
                    home.path + "/.atuin/bin/atuin", home.path + "/.cargo/bin/atuin"], "candidates")
        let bin = root.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin.appendingPathComponent("folder"), withIntermediateDirectories: true)
        let plain = bin.appendingPathComponent("plain"), tool = bin.appendingPathComponent("tool"), link = bin.appendingPathComponent("link")
        try Data().write(to: plain)
        try Data().write(to: tool)
        try require(chmod(tool.path, 0o700) == 0, "chmod")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: tool)
        let missing = bin.appendingPathComponent("missing")
        try require(TerminalHistory.executable([missing, bin.appendingPathComponent("folder"), plain, link, tool]) == link,
                    "first regular executable, through a link")
        try require(TerminalHistory.executable([missing, plain]) == nil, "none")
        print("PASS · atuin output newest first, deduplicated and capped. Executable lookup")
    }

    static func catalog(_ root: URL) throws {
        let first = root.appendingPathComponent("first"), second = root.appendingPathComponent("second")
        let outside = root.appendingPathComponent("outside")
        func app(_ folder: URL, _ name: String, _ info: [String: String]?) throws {
            let contents = folder.appendingPathComponent(name).appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            if let info {
                try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                    .write(to: contents.appendingPathComponent("Info.plist"))
            }
        }
        try app(first, "Zed.app", ["CFBundleIdentifier": "dev.zed", "CFBundleName": "Zed"])
        try app(first, "NoPlist.app", nil)
        try app(first, "NoID.app", ["CFBundleName": "No ID"])
        try app(first, "Empty.app", ["CFBundleIdentifier": ""])
        try app(first, "Display.app", ["CFBundleIdentifier": "com.display", "CFBundleName": "Short", "CFBundleDisplayName": "Long Name"])
        try app(first, "Named.app", ["CFBundleIdentifier": "com.named", "CFBundleDisplayName": ""])
        try app(first, ".Hidden.app", ["CFBundleIdentifier": "com.hidden"])
        try app(outside, "Real.app", ["CFBundleIdentifier": "com.linked", "CFBundleName": "Linked"])
        try Data().write(to: first.appendingPathComponent("notes.txt"))
        try FileManager.default.createSymbolicLink(at: first.appendingPathComponent("Linked.app"),
                                                   withDestinationURL: outside.appendingPathComponent("Real.app"))
        try FileManager.default.createSymbolicLink(at: first.appendingPathComponent("Broken.app"),
                                                   withDestinationURL: outside.appendingPathComponent("Gone.app"))
        try app(second, "Zed Copy.app", ["CFBundleIdentifier": "dev.zed", "CFBundleName": "Zed Copy"])
        try app(second, "Alpha.app", ["CFBundleIdentifier": "com.alpha"])
        let apps = AppCatalog.scan([first, second, root.appendingPathComponent("absent")])
        try require(apps.map(\.name) == ["Alpha", "Linked", "Long Name", "Named", "Zed"], "names \(apps.map(\.name))")
        try require(apps.first { $0.bundleID == "dev.zed" }?.url.deletingLastPathComponent().lastPathComponent == "first",
                    "first directory wins")
        let home = root.appendingPathComponent("home")
        try require(AppCatalog.directories(home: home).map(\.path) == ["/Applications", "/Applications/Utilities",
                    "/System/Applications", "/System/Applications/Utilities", home.path + "/Applications"], "directories")
        print("PASS · app catalog names, duplicates, links and skipped bundles")
    }
}
