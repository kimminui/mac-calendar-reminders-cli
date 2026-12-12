import Foundation

public enum DateText {
    public static func zone(_ name: String?) throws -> TimeZone {
        guard let name else { return .current }
        guard let zone = TimeZone(identifier: name) else {
            throw CLIError(code: "INVALID_ARGUMENT", message: "Use a time zone such as Asia/Seoul or UTC.")
        }
        return zone
    }

    public static func day(_ date: Date, in timeZone: TimeZone) -> String {
        let calendar = gregorian(in: timeZone)
        return String(
            format: "%04d-%02d-%02d",
            calendar.component(.year, from: date),
            calendar.component(.month, from: date),
            calendar.component(.day, from: date)
        )
    }

    public static func timestamp(_ date: Date, in timeZone: TimeZone) -> String {
        Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: timeZone).format(date)
    }

    /// Use the next local day's start as an exclusive bound, including on DST transitions.
    public static func dayInterval(
        _ value: String?, in timeZone: TimeZone, now: Date = Date()
    ) throws -> DateInterval {
        let calendar = gregorian(in: timeZone)
        let invalidDate = CLIError(code: "INVALID_ARGUMENT", message: "Use a valid date in YYYY-MM-DD format.")
        let date: Date
        if let value {
            // Calendar normalizes impossible dates, so check the round trip too.
            guard let match = value.wholeMatch(of: /([0-9]{4})-([0-9]{2})-([0-9]{2})/),
                  let year = Int(match.1), year > 0,
                  let month = Int(match.2), let dayOfMonth = Int(match.3),
                  let parsed = calendar.date(from: DateComponents(year: year, month: month, day: dayOfMonth)),
                  day(parsed, in: timeZone) == value else {
                throw invalidDate
            }
            date = parsed
        } else {
            date = now
        }
        guard let interval = calendar.dateInterval(of: .day, for: date) else { throw invalidDate }
        return interval
    }

    private static func gregorian(in timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}
