import Foundation

public enum Service: String, Codable, CaseIterable, Sendable {
    case events, reminders
}

public enum AccessState: String, Codable, Sendable {
    case notDetermined, restricted, denied, writeOnly, fullAccess, unknown
}

public struct ContainerInfo: Encodable, Sendable {
    public let id: String
    public let title: String
    public let source: String
    public let writable: Bool
    public let isDefault: Bool

    public init(id: String, title: String, source: String, writable: Bool, isDefault: Bool) {
        self.id = id
        self.title = title
        self.source = source
        self.writable = writable
        self.isDefault = isDefault
    }
}

public struct AgendaItem: Encodable, Sendable {
    public let kind: Service
    public let id: String
    public let containerID: String
    public let title: String
    /// Local ISO date or timestamp. For reminders this is the due date.
    public let start: String
    public let end: String?
    public let allDay: Bool
    public let completed: Bool?
    public let occurrence: String?

    public init(kind: Service, id: String, containerID: String, title: String, start: String,
                end: String?, allDay: Bool, completed: Bool?, occurrence: String?) {
        self.kind = kind
        self.id = id
        self.containerID = containerID
        self.title = title
        self.start = start
        self.end = end
        self.allDay = allDay
        self.completed = completed
        self.occurrence = occurrence
    }
}

public struct CLIError: Error, Encodable, Equatable, Sendable {
    public let code: String
    public let message: String

    public init(code: String, message: String) {
        self.code = code
        self.message = message
    }
}

@MainActor
public protocol AgendaReader {
    func status(_ service: Service) -> AccessState
    func request(_ service: Service) async throws -> AccessState
    func containers(_ service: Service) throws -> [ContainerInfo]
    func events(in interval: DateInterval, timeZone: TimeZone, calendarIDs: [String]?) throws -> [AgendaItem]
    func reminders(
        in interval: DateInterval, timeZone: TimeZone, listIDs: [String]?, includeCompleted: Bool
    ) async throws -> [AgendaItem]
}

public struct DailyAgenda: Encodable, Sendable {
    public let date: String
    public let timeZone: String
    public let sources: [Service]
    public let items: [AgendaItem]

    /// An unavailable requested source must never appear as an empty, free day.
    @MainActor
    public static func read(
        from reader: any AgendaReader, date: String?, zone: String?, only: Service? = nil,
        calendarIDs: [String] = [], listIDs: [String] = [], includeCompleted: Bool = false
    ) async throws -> DailyAgenda {
        let tz = try DateText.zone(zone)
        let interval = try DateText.dayInterval(date, in: tz)
        let sources = only.map { [$0] } ?? Service.allCases
        if (only == .events && (!listIDs.isEmpty || includeCompleted)) ||
           (only == .reminders && !calendarIDs.isEmpty) {
            throw CLIError(code: "INVALID_ARGUMENT", message: "A filter targets an excluded service.")
        }
        let missing = sources.filter { reader.status($0) != .fullAccess }
        guard missing.isEmpty else {
            let names = missing.map(\.rawValue).joined(separator: ", ")
            throw CLIError(
                code: "PERMISSION_REQUIRED",
                message: "Full access required for \(names). Check 'macagenda auth status' or select --only."
            )
        }
        var items = [AgendaItem]()
        if sources.contains(.events) {
            items += try reader.events(
                in: interval, timeZone: tz, calendarIDs: calendarIDs.isEmpty ? nil : calendarIDs
            )
        }
        if sources.contains(.reminders) {
            items += try await reader.reminders(
                in: interval, timeZone: tz, listIDs: listIDs.isEmpty ? nil : listIDs,
                includeCompleted: includeCompleted
            )
        }

        // Parse each timed value once. Text sorting would misorder the repeated hour at DST fall-back.
        let parser = Date.ISO8601FormatStyle()
        let sorted = try items.map { item in
            let instant = item.allDay ? Date.distantPast : try parser.parse(item.start)
            return (instant, item)
        }.sorted { lhs, rhs in
            if lhs.0 != rhs.0 { return lhs.0 < rhs.0 }
            let a = lhs.1, b = rhs.1
            return (a.start, a.title, a.id) < (b.start, b.title, b.id)
        }.map(\.1)
        return DailyAgenda(
            date: DateText.day(interval.start, in: tz), timeZone: tz.identifier,
            sources: sources, items: sorted
        )
    }
}
