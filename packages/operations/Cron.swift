import Foundation

/// Five-field cron (minute hour day-of-month month day-of-week) in a named time zone.
package struct Cron: Sendable {
    package let text: String
    let minutes, hours, days, months, weekdays: Set<Int>
    let anyDay, anyWeekday: Bool
    let zone: TimeZone

    package init(_ text: String, zone: String) throws {
        guard let tz = TimeZone(identifier: zone) else { throw LedgerError(description: "unknown time zone \(zone)") }
        let fields = text.split(separator: " ").map(String.init)
        guard fields.count == 5 else { throw LedgerError(description: "cron needs five fields: minute hour day month weekday") }
        self.text = text
        self.zone = tz
        minutes = try Self.field(fields[0], 0...59)
        hours = try Self.field(fields[1], 0...23)
        days = try Self.field(fields[2], 1...31)
        months = try Self.field(fields[3], 1...12)
        weekdays = Set(try Self.field(fields[4], 0...7).map { $0 % 7 })
        anyDay = fields[2] == "*"
        anyWeekday = fields[4] == "*"
    }

    static func field(_ text: String, _ range: ClosedRange<Int>) throws -> Set<Int> {
        var out = Set<Int>()
        for part in text.split(separator: ",") {
            let pieces = part.split(separator: "/", maxSplits: 1)
            let step = pieces.count == 2 ? Int(pieces[1]) : 1
            guard let step, step > 0 else { throw LedgerError(description: "bad cron step in \(text)") }
            var span = range
            if pieces[0] != "*" {
                let bounds = pieces[0].split(separator: "-", maxSplits: 1).map { Int($0) }
                guard let low = bounds.first ?? nil, let high = bounds.count == 2 ? bounds[1] : (pieces.count == 2 ? range.upperBound : low),
                      range.contains(low), range.contains(high), low <= high else {
                    throw LedgerError(description: "cron value out of range in \(text)")
                }
                span = low...high
            }
            out.formUnion(stride(from: span.lowerBound, through: span.upperBound, by: step))
        }
        return out
    }

    /// The first fire strictly after `date`, searching up to a year ahead.
    package func next(after date: Date) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let start = date.addingTimeInterval(60 - date.timeIntervalSince1970.truncatingRemainder(dividingBy: 60))
        var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: start)
        let limit = start.addingTimeInterval(366 * 24 * 3600)
        while let candidate = calendar.date(from: parts), candidate <= limit {
            let c = calendar.dateComponents([.month, .day, .weekday, .hour, .minute], from: candidate)
            guard let month = c.month, months.contains(month) else {
                parts = calendar.dateComponents([.year, .month], from: calendar.date(byAdding: .month, value: 1, to: candidate)!)
                parts.day = 1; parts.hour = 0; parts.minute = 0
                continue
            }
            let dayOK = days.contains(c.day!), weekdayOK = weekdays.contains(c.weekday! - 1)
            // Standard cron: when both are restricted, either matches.
            let matchesDay = anyDay && anyWeekday ? true : anyDay ? weekdayOK : anyWeekday ? dayOK : (dayOK || weekdayOK)
            guard matchesDay else {
                parts = calendar.dateComponents([.year, .month, .day], from: calendar.date(byAdding: .day, value: 1, to: candidate)!)
                parts.hour = 0; parts.minute = 0
                continue
            }
            guard hours.contains(c.hour!) else {
                parts = calendar.dateComponents([.year, .month, .day, .hour], from: calendar.date(byAdding: .hour, value: 1, to: candidate)!)
                parts.minute = 0
                continue
            }
            guard minutes.contains(c.minute!) else {
                parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: candidate.addingTimeInterval(60))
                continue
            }
            return candidate
        }
        return nil
    }
}
