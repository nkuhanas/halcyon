import ActivityRead
import Foundation
import HalcyonActivity
import HalcyonEvents
import Synchronization

@main
enum ActivityTool {
    private static func warning(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args == ["--help"] { print(ActivityQuery.usage); return }
        guard let query = try? ActivityQuery(args), getuid() == geteuid(), getuid() != 0 else {
            warning(ActivityQuery.usage)
            exit(64)
        }
        umask(0o077)
        do {
            if let days = query.retention {
                try Journal.local.append([], days: days)
                EventSignal(.activity).publish()
                print("Local retention · \(days) days · at most \(Journal.limit) journal entries")
                return
            }
            try show(query)
        } catch {
            warning("Activity unavailable · check the private log directory, journal version and free space.")
            exit(74)
        }
    }

    static func show(_ query: ActivityQuery) throws {
        let reports = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true)
        // Subscribe before seeding. The explicit follow command also
        // reconciles periodically for crash reports and missed signals.
        let wake = DispatchSemaphore(value: 0)
        let pending = Mutex(false)
        let token = query.follow ? EventSignal(.activity).subscribe(on: .global(qos: .utility)) {
            if pending.withLock({ dirty in defer { dirty = true }; return !dirty }) { wake.signal() }
        } : nil
        defer { token?.cancel() }
        var cursor: ActivityCursor?
        var first = true
        var known = Set<String>()
        var nextScan: UInt64 = 0
        var partial = false
        repeat {
            let now = ActivityItem.now
            let (next, delivery) = try Journal.local.updates(after: cursor, limit: Journal.limit, now: now)
            let snapshot = delivery.snapshot
            let since = query.cutoff(now: now, days: snapshot.days)
            if delivery.gap { warning("Activity gap · replaced stream, retention or corruption. Showing a new snapshot.") }
            cursor = next
            var rows = snapshot.rows
            let uptime = DispatchTime.now().uptimeNanoseconds
            if query.reports && uptime >= nextScan {
                do {
                    let system = try CrashReports.rows(in: reports, since: since, through: now)
                    var scanned = Set<String>()
                    for row in system {
                        let key = "\(row.item.app.rawValue).\(row.item.timeMS)"
                        if !known.contains(key) { rows.append(row) }
                        scanned.insert(key)
                    }
                    known = scanned
                    partial = false
                } catch {
                    if !partial { warning("Partial coverage · macOS crash headers unavailable or over scan limit") }
                    partial = true
                }
                nextScan = uptime + 5_000_000_000
            }
            let selected = rows.filter { query.matches($0, since: since) }.sorted { $0.item.timeMS < $1.item.timeMS }
            let lines = try query.display(first ? Array(selected.suffix(query.limit)) : selected)
            if !lines.isEmpty {
                try FileHandle.standardOutput.write(contentsOf: Data((lines.joined(separator: "\n") + "\n").utf8))
            } else if !query.json && first {
                warning("No matching Halcyon events · journal retention \(snapshot.days)d, up to \(Journal.limit) entries")
            }
            first = false
            if query.follow {
                _ = wake.wait(timeout: .now() + .seconds(5))
                pending.withLock { $0 = false }
            }
        } while query.follow
    }
}
