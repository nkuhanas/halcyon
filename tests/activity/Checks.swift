import ActivityRead
import Foundation
import HalcyonActivity
import SQLite3
import Synchronization

struct Check: Error { let name: String }
func expect(_ flag: Bool, _ name: String) throws {
    guard flag else { throw Check(name: name) }
}
private func refuse(_ name: String, _ body: () throws -> Void) throws {
    do { try body() } catch { return }
    throw Check(name: name)
}

@main
enum Checks {
    static let build = "0123456789ab"
    static let run = "abcdef123456"

    static func row(_ time: Int64, _ severity: Severity = .info, _ product: Product = .wm) -> ActivityRow {
        .init(build: build, item: ActivityItem(product, session: run, severity, .interrupted, .frameMismatch, timeMS: time))
    }

    @MainActor static func main() {
        do {
            umask(0o077)
            let args = Array(CommandLine.arguments.dropFirst())
            if args.count == 3, args[0] == "emit", let id = UUID(uuidString: args[2]) {
                try publish(URL(fileURLWithPath: args[1]), id: id)
                return
            }
            if args.count == 3, args[0] == "peer", let app = Product(rawValue: args[2]) {
                let journal = Journal(root: URL(fileURLWithPath: args[1]))
                for _ in 0..<10 {
                    try journal.append(Array(repeating: row(ActivityItem.now, .info, app), count: 10))
                }
                return
            }
            guard args.isEmpty else { throw Check(name: "unexpected arguments") }
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: temp) }
            try storage(temp)
            try processes(temp)
            try pressure()
            try reports(temp)
            try filters()
            try subscriptions(temp)
        } catch {
            FileHandle.standardError.write(Data("Activity check failed · \(error)\n".utf8))
            exit(1)
        }
    }

    static func storage(_ temp: URL) throws {
        let app = temp.appendingPathComponent("private")
        let journal = Journal(root: app)
        let db = app.appendingPathComponent("events.sqlite3")
        let now = ActivityItem.now
        try expect(try journal.read().rows.isEmpty && !FileManager.default.fileExists(atPath: app.path), "passive query")
        let latest = row(now)
        try journal.append([row(now - 8 * 86_400_000), row(now - 86_400_000), latest], now: now)
        let result = try journal.read(now: now)
        try expect(result.days == 7 && result.rows.count == 2 && result.rows.last == latest,
                   "retention and readback")
        try expect(try journal.read(after: result.highWater).rows.isEmpty, "cursor")
        try journal.append([], now: now + 2, days: 1)
        try expect(try journal.read(now: now + 2).rows.count == 1, "shorten retention")
        try expect(try journal.read(now: now + 86_400_001).rows.isEmpty, "passive expiry")
        try refuse("invalid days") { try journal.append([], days: 0) }
        try refuse("invalid build") { try journal.append([.init(build: "sensitive", item: row(now).item)]) }
        try refuse("invalid session") {
            try journal.append([.init(build: build, item: .init(.bar, session: "sensitive", .error, .failed))])
        }
        for _ in 0..<34 { try journal.append(Array(repeating: row(now), count: 128)) }
        let full = try journal.read()
        try expect(full.rows.count == Journal.limit && full.invalid == 0, "trim")
        var s = stat()
        try expect(lstat(db.path, &s) == 0 && s.st_mode & 0o777 == 0o600 && s.st_size <= 4_194_304, "size and mode")
        let link = temp.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app)
        try refuse("symlink directory") { _ = try Journal(root: link).read() }
        try expect(chmod(app.path, 0o755) == 0, "chmod")
        try refuse("public folder") { try journal.append([row(now)]) }
        try expect(chmod(app.path, 0o700) == 0, "chmod private")
        try FileManager.default.linkItem(at: db, to: temp.appendingPathComponent("hard"))
        try refuse("hardlink") { _ = try journal.read() }
        try FileManager.default.removeItem(at: temp.appendingPathComponent("hard"))
        var handle: OpaquePointer?
        try expect(sqlite3_open(db.path, &handle) == SQLITE_OK, "open fixture")
        try expect(sqlite3_exec(handle, "UPDATE events SET body=x'00' WHERE id=(SELECT max(id) FROM events)", nil, nil, nil) == SQLITE_OK,
                   "damaged row")
        sqlite3_close(handle)
        let damaged = try journal.read()
        try expect(damaged.rows.count == Journal.limit - 1 && damaged.invalid == 1, "isolate corruption")
        try FileManager.default.removeItem(at: db)
        try FileManager.default.createSymbolicLink(at: db, withDestinationURL: temp.appendingPathComponent("unrelated"))
        try refuse("symlink database") { try journal.append([row(now)]) }
        print("PASS · private bounded journal, expiry, cursor, corruption and redirected files")
    }

    static func processes(_ temp: URL) throws {
        let target = temp.appendingPathComponent("concurrent")
        let apps: [Product] = [.wm, .bar, .capture, .shadow]
        let children = try apps.map { product in
            let child = Process()
            child.executableURL = Bundle.main.executableURL
            child.arguments = ["peer", target.path, product.rawValue]
            try child.run()
            return child
        }
        for child in children { child.waitUntilExit() }
        try expect(children.allSatisfy { $0.terminationStatus == 0 }, "writer exited")
        let snapshot = try Journal(root: target).read()
        for app in apps {
            try expect(snapshot.rows.filter { $0.item.app == app }.count == 100, "multiprocess \(app.rawValue)")
        }
        print("PASS · 4 concurrent writers, 400/400 records recovered")
    }

    static func pressure() throws {
        let blocked = DispatchSemaphore(value: 0), ready = DispatchSemaphore(value: 0)
        let rows = Mutex([ActivityRow]())
        let delayed = ActivitySession(.wm) { batch in
            if rows.withLock({ $0.isEmpty }) {
                ready.signal()
                _ = blocked.wait(timeout: .now() + 5)
            }
            rows.withLock { $0 += batch }
        }
        delayed.record(.info, .started)
        try expect(ready.wait(timeout: .now() + 5) == .success, "worker did not start")
        var nanos = [UInt64]()
        for _ in 0..<1000 {
            let t = DispatchTime.now().uptimeNanoseconds
            delayed.record(.info, .ready)
            nanos.append(DispatchTime.now().uptimeNanoseconds - t)
        }
        delayed.record(.crash, .failed, .writerCrash)
        try expect(!delayed.drainBeforeExit(milliseconds: 1), "worker unexpectedly free")
        blocked.signal()
        try expect(delayed.drainBeforeExit(milliseconds: 5000), "worker did not exit")
        let events = rows.withLock { $0.map(\.item) }
        try expect(events.count == 59 && events.last?.count == 944 && events.last?.reason == .overflow
                   && events.contains { $0.level == .crash }, "saturation accounting")
        nanos.sort()
        print("PASS · stalled writer, 56/1000 ordinary retained, 944 reported drops, reserved crash retained")
        print("Stalled enqueue including shedding · n=1000 · p50 \(nanos[499]) p95 \(nanos[949]) p99 \(nanos[989]) max \(nanos[999]) ns")
        let attempts = Mutex(0)
        let recovery = ActivitySession(.bar) { batch in
            if attempts.withLock({ $0 += 1; return $0 }) == 1 { throw ActivityFailure.storage }
            rows.withLock { $0 = batch }
        }
        recovery.record(.error, .controlFailed)
        try expect(recovery.drainBeforeExit(milliseconds: 5000), "storage outage")
        recovery.record(.info, .recovered)
        try expect(recovery.drainBeforeExit(milliseconds: 5000), "storage recovery")
        try expect(rows.withLock { $0.count == 2 && $0.last?.item.reason == .storage }, "unreported write loss")
    }

    static func reports(_ temp: URL) throws {
        let dir = temp.appendingPathComponent("reports")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        let header = #"{"timestamp":"2026-01-02 09:08:07.123 +0000","name":"halcyon-bar","bug_type":"309","incident_id":"private"}"#
        for (i, text) in [header, header.replacingOccurrences(of: "309", with: "288"),
                          header.replacingOccurrences(of: "bar", with: "wm"), "bad", String(repeating: " ", count: 4100) + header].enumerated() {
            let path = dir.appendingPathComponent("halcyon-bar-2026-0\(i).ips")
            try Data((text + "\n" + #"{"notes":"hidden body"}"#).utf8).write(to: path)
        }
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("halcyon-bar-2026-10.ips"),
                                                    withDestinationURL: dir.appendingPathComponent("halcyon-bar-2026-00.ips"))
        let rows = try CrashReports.rows(in: dir, since: 0, through: 2_000_000_000_000)
        try expect(rows.count == 1 && rows.first?.item.event == .report && rows.first?.item.app == .bar, "IPS match")
        let line = try ActivityQuery(["--json"]).display(rows).joined()
        try expect(!line.contains("hidden") && !line.contains("private") && !line.contains("session")
                   && line.contains("macOS") && !line.contains("build"), "leaked report")
        print("PASS · crash metadata, non-crash, foreign, oversized and symlink rejection")
    }

    static func filters() throws {
        let now = ActivityItem.now
        let q = try ActivityQuery(["--app", "wm", "--issues", "--since", "5m", "--session", run])
        let items = [row(now - 300001, .crash), row(now, .info), row(now, .error, .capture), row(now, .warning)]
        let results = items.filter { q.matches($0, since: q.cutoff(now: now, days: 7)) }
        try expect(results.count == 1 && results.first == items.last, "filters")
        for args in [["--json", "--json"], ["--limit", "4097"], ["--since", "bad"], ["--retain-days", "1", "--follow"],
                     ["--app", "foreign"], ["--session", "secret"], ["--since", "999999999999999999999999999d"]] {
            try refuse("invalid query") { _ = try ActivityQuery(args) }
        }
        try expect(try q.display(results).joined().contains("frameMismatch"), "text")
        print("PASS · matched product, severity, session, relative time and valid output")
    }
}
