import Foundation
import HalcyonActivity

package struct ActivityQuery: Sendable {
    package static let usage = """
        tools/apps.sh log [--issues] [--app APP] [--since 15m|2h|7d] [--limit 1..4096]
                          [--session ID] [--json] [--follow] [--journal-only]
        tools/apps.sh log --retain-days 1..30
        Default: latest 40 events, oldest first, local time. JSON emits one record per line.
        Issues include warnings, errors and crashes. Report times are macOS report dates.
        Applications: \(Product.allCases.map(\.rawValue).joined(separator: ", ")).
        """
    package private(set) var json = false
    package private(set) var follow = false
    package private(set) var issues = false
    package private(set) var reports = true
    package private(set) var app: Product?
    package private(set) var retention: Int?
    package private(set) var limit = 40
    private var sinceMS: Int64?
    private var session: String?

    package init(_ args: [String]) throws {
        var rest = args.makeIterator()
        var seen = Set<String>()
        while let flag = rest.next() {
            guard seen.insert(flag).inserted else { throw ActivityFailure.query }
            switch flag {
            case "--json": json = true
            case "--follow": follow = true
            case "--issues": issues = true
            case "--journal-only": reports = false
            case "--session":
                guard let value = rest.next(), ActivityItem.validID(value) else { throw ActivityFailure.query }
                session = value
            case "--app":
                guard let value = rest.next().flatMap(Product.init(rawValue:)) else { throw ActivityFailure.query }
                app = value
            case "--limit":
                guard let value = rest.next().flatMap(Int.init), (1...Journal.limit).contains(value)
                else { throw ActivityFailure.query }
                limit = value
            case "--retain-days":
                guard args.count == 2, let value = rest.next().flatMap(Int.init), (1...30).contains(value)
                else { throw ActivityFailure.query }
                retention = value
            case "--since":
                guard let raw = rest.next(), let amount = Int64(raw.dropLast()), (1...43200).contains(amount),
                      let unit = raw.last, let multiplier = ["m": Int64(60000), "h": 3600000, "d": 86400000][String(unit)],
                      amount * multiplier <= 30 * 86_400_000 else { throw ActivityFailure.query }
                sinceMS = amount * multiplier
            default: throw ActivityFailure.query
            }
        }
    }

    package func cutoff(now: Int64, days: Int) -> Int64 {
        now - min(sinceMS ?? Int64.max, Int64(days) * 86_400_000)
    }

    package func matches(_ row: ActivityRow, since: Int64) -> Bool {
        let event = row.item
        return event.timeMS >= since && (!issues || event.level != .info)
            && (app == nil || app == event.app) && (session == nil || session == event.session)
    }

    package func display(_ rows: [ActivityRow]) throws -> [String] {
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try rows.map { row in
            let item = row.item
            let date = Date(timeIntervalSince1970: Double(item.timeMS) / 1_000)
            if json {
                let report = item.event == .report
                let data = Output(timeMS: item.timeMS, uptimeNS: report ? nil : item.uptimeNS, source: report ? "macOS" : "journal",
                                  app: item.app, level: item.level, event: item.event, reason: item.reason, count: item.count,
                                  session: report ? nil : item.session, build: report || row.build == "000000000000" ? nil : row.build)
                return String(decoding: try encoder.encode(data), as: UTF8.self)
            }
            let reason = item.reason == .none ? "" : " · " + item.reason.rawValue
            let repeats = item.count > 1 ? " ×\(item.count)" : ""
            let identity = item.event == .report ? "macOS report time" :
                "build " + (row.build == "000000000000" ? "unknown" : row.build) + " · run " + item.session
            return "\(clock.string(from: date))  \(item.app.rawValue)  \(item.level.rawValue)  "
                + item.event.rawValue + reason + repeats + "  [\(identity)]"
        }
    }

    private struct Output: Encodable {
        let timeMS: Int64
        let uptimeNS: UInt64?
        let source: String
        let app: Product
        let level: Severity
        let event: ActivityEvent
        let reason: Cause
        let count: Int
        let session, build: String?
    }
}
