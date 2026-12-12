import Foundation

/// Dates, local wall clocks and absolute instants are deliberately distinct.
public enum Temporal {
    public static func isDay(_ text: String) -> Bool {
        text.wholeMatch(of: /[0-9]{4}-[0-9]{2}-[0-9]{2}/) != nil
    }

    public static func offsetZone(_ text: String) throws -> TimeZone {
        guard let parts = text.wholeMatch(
            of: /[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(Z|[+-][0-9]{2}:[0-9]{2})/
        ) else { throw invalid }
        if parts.1 == "Z" { return .gmt }
        let value = parts.1
        guard let hour = Int(value.dropFirst().prefix(2)), let minute = Int(value.suffix(2)),
              hour <= 14, minute < 60, hour < 14 || minute == 0,
              let zone = TimeZone(secondsFromGMT: (value.first == "-" ? -1 : 1) * (3600 * hour + 60 * minute))
        else { throw invalid }
        return zone
    }

    public static func instant(_ text: String) throws -> Date {
        try local(String(text.prefix(19)), in: offsetZone(text), rejectAmbiguous: false)
    }

    public static func date(_ text: String, in zone: TimeZone) throws -> Date {
        if isDay(text) { return try DateText.dayInterval(text, in: zone).start }
        if text.utf8.count == 19 { return try local(text, in: zone, rejectAmbiguous: true) }
        return try instant(text)
    }

    /// EventKit can supply a floating wall clock that falls inside a gap or fold
    /// in the *viewer's* zone. Use the same Calendar resolution as its components.
    /// Never normalize a newly supplied CLI time through this path.
    static func storedDate(_ text: String, in zone: TimeZone) throws -> Date {
        if text.utf8.count == 10 { return try DateText.dayInterval(text, in: zone).start }
        if text.utf8.count != 19 {
            // Stored instants are already formatted by the adapter. Avoid a
            // calendar search per endpoint when sorting large event windows.
            guard let date = try? Date(text, strategy: .iso8601) else { throw invalid }
            return date
        }
        let wall = try local(text, in: .gmt, rejectAmbiguous: false)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: wall)
        calendar.timeZone = zone
        guard let result = calendar.date(from: parts) else { throw invalid }
        return result
    }

    private static var invalid: CLIError {
        CLIError(code: "INVALID_ARGUMENT", message: "Use a valid date or ISO timestamp with seconds and an explicit offset.")
    }

    private static func local(_ text: String, in zone: TimeZone, rejectAmbiguous: Bool) throws -> Date {
        guard let parts = text.wholeMatch(of: /([0-9]{4}-[0-9]{2}-[0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})/),
              let hour = Int(parts.2), let minute = Int(parts.3), let second = Int(parts.4),
              hour < 24, minute < 60, second < 60 else { throw invalid }
        let day = try DateText.dayInterval(String(parts.1), in: zone)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let match = DateComponents(hour: hour, minute: minute, second: second)
        let before = day.start.addingTimeInterval(-1)
        guard let date = calendar.nextDate(after: before, matching: match, matchingPolicy: .strict),
              date < day.end else { throw invalid }
        if rejectAmbiguous,
           let last = calendar.nextDate(after: before, matching: match, matchingPolicy: .strict, repeatedTimePolicy: .last),
           last != date, last < day.end {
            throw CLIError(code: "INVALID_ARGUMENT", message: "Ambiguous local time. Supply an explicit offset.")
        }
        return date
    }
}

public struct RepeatRule: Sendable {
    public let frequency: String
    public let interval: Int
    public let count: Int?

    public var text: String {
        if let count { return "\(frequency):\(interval):\(count)" }
        return interval == 1 ? frequency : "\(frequency):\(interval)"
    }

    public init(_ text: String) throws {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count), let first = parts.first,
              ["daily", "weekly", "monthly", "yearly"].contains(String(first)),
              parts.dropFirst().allSatisfy({ (1...Int(Int32.max)).contains(Int($0) ?? 0) })
        else {
            throw CLIError(code: "INVALID_ARGUMENT", message: "Use daily, weekly, monthly or yearly with optional :interval[:count].")
        }
        frequency = String(first)
        interval = parts.count > 1 ? Int(parts[1]) ?? 1 : 1
        count = parts.count > 2 ? Int(parts[2]) : nil
    }
}
