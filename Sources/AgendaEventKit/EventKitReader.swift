import AgendaCore
import EventKit
import Foundation

private extension Service {
    var entity: EKEntityType {
        switch self {
        case .events: .event
        case .reminders: .reminder
        }
    }
}

private extension DateComponents {
    var isDateOnly: Bool { hour == nil && minute == nil && second == nil }
}

@MainActor
public final class EventKitReader: AgendaReader {
    // Status and diagnostics must work without opening a store.
    private lazy var store = EKEventStore()

    public init() {}

    public func status(_ service: Service) -> AccessState {
        switch EKEventStore.authorizationStatus(for: service.entity) {
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        case .denied: .denied
        case .writeOnly: .writeOnly
        case .fullAccess: .fullAccess
        @unknown default: .unknown
        }
    }

    public func request(_ service: Service) async throws -> AccessState {
        let before = status(service)
        guard before == .notDetermined || before == .writeOnly else { return before }
        do {
            switch service {
            case .events: _ = try await store.requestFullAccessToEvents()
            case .reminders: _ = try await store.requestFullAccessToReminders()
            }
        } catch {
            throw CLIError(code: "AUTH_FAILED", message: "EventKit could not request access to \(service.rawValue).")
        }
        return status(service)
    }

    private func requireAccess(_ service: Service) throws {
        guard status(service) == .fullAccess else {
            throw CLIError(code: "PERMISSION_REQUIRED", message: "Full access to \(service.rawValue) is required.")
        }
    }

    public func containers(_ service: Service) throws -> [ContainerInfo] {
        try requireAccess(service)
        let defaultCalendar = switch service {
        case .events: store.defaultCalendarForNewEvents
        case .reminders: store.defaultCalendarForNewReminders()
        }
        return store.calendars(for: service.entity).map { calendar in
            ContainerInfo(
                id: calendar.calendarIdentifier,
                title: calendar.title,
                source: calendar.source?.title ?? "",
                writable: calendar.allowsContentModifications,
                isDefault: calendar.calendarIdentifier == defaultCalendar?.calendarIdentifier
            )
        }
    }

    private func selectedCalendars(_ service: Service, ids: [String]?) throws -> [EKCalendar]? {
        try requireAccess(service)
        guard let ids else { return nil }
        let requested = Set(ids)
        let selected = store.calendars(for: service.entity).filter { requested.contains($0.calendarIdentifier) }
        guard !requested.isEmpty, Set(selected.map(\.calendarIdentifier)) == requested else {
            throw CLIError(code: "NOT_FOUND", message: "Check the selected calendar or list IDs.")
        }
        return selected
    }

    public func events(
        in interval: DateInterval, timeZone: TimeZone, calendarIDs: [String]?
    ) throws -> [AgendaItem] {
        let calendars = try selectedCalendars(.events, ids: calendarIDs)
        // Floating dates arrive in the system zone. Fetch across the date line
        // when necessary, then filter in the requested zone.
        let padding: TimeInterval = timeZone == .current ? 0 : 2 * 86_400
        guard interval.duration + 2 * padding <= 4 * 365 * 86_400 else {
            throw CLIError(code: "INVALID_RANGE", message: "EventKit cannot query this entire interval at once.")
        }
        let predicate = store.predicateForEvents(
            withStart: interval.start.addingTimeInterval(-padding),
            end: interval.end.addingTimeInterval(padding),
            calendars: calendars
        )
        return store.events(matching: predicate).compactMap { event in
            guard event.status != .canceled, let calendar = event.calendar,
                let start = event.startDate, let end = event.endDate
            else { return nil }

            let floating = event.isAllDay || event.timeZone == nil
            let from = floating ? Self.wallTime(start, allDay: event.isAllDay, in: timeZone) : start
            let to = floating ? Self.wallTime(end, allDay: event.isAllDay, in: timeZone) : end
            // A zero-duration event belongs to the day on which it starts.
            let overlaps = from == to ? from >= interval.start : to > interval.start
            guard from < interval.end, overlaps else { return nil }
            return AgendaItem(
                kind: .events,
                id: event.eventIdentifier ?? event.calendarItemIdentifier,
                containerID: calendar.calendarIdentifier,
                title: event.title ?? "",
                start: event.isAllDay ? DateText.day(start, in: .current) : DateText.timestamp(from, in: timeZone),
                end: event.isAllDay ? DateText.day(end, in: .current) : DateText.timestamp(to, in: timeZone),
                allDay: event.isAllDay,
                completed: nil,
                occurrence: event.occurrenceDate.map { DateText.timestamp($0, in: timeZone) }
            )
        }
    }

    nonisolated static func wallTime(
        _ date: Date, allDay: Bool, from original: TimeZone = .current, in timeZone: TimeZone
    ) -> Date {
        guard timeZone != original else { return date }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = original
        // A day can start at 01:00. Preserve only the civil date for all-day boundaries.
        var fields: Set<Calendar.Component> = [.year, .month, .day]
        if !allDay { fields.formUnion([.hour, .minute, .second]) }
        let parts = calendar.dateComponents(fields, from: date)
        calendar.timeZone = timeZone
        return calendar.date(from: parts) ?? date
    }

    public func reminders(
        in interval: DateInterval, timeZone: TimeZone, listIDs: [String]?, includeCompleted: Bool
    ) async throws -> [AgendaItem] {
        let lists = try selectedCalendars(.reminders, ids: listIDs)
        // The completed-reminders predicate filters by completion date. To
        // include completed items we have to filter their due dates locally.
        let predicate = includeCompleted
            ? store.predicateForReminders(in: lists)
            : store.predicateForIncompleteReminders(
                withDueDateStarting: interval.start.addingTimeInterval(-2 * 86_400),
                ending: interval.end.addingTimeInterval(2 * 86_400),
                calendars: lists
            )
        let items: [AgendaItem] = try await withCheckedThrowingContinuation { continuation in
            // EventKit may deliver on a background queue. Transfer only plain values.
            _ = store.fetchReminders(matching: predicate) { @Sendable reminders in
                guard let reminders else {
                    continuation.resume(throwing: CLIError(code: "FETCH_FAILED", message: "Cannot read reminders."))
                    return
                }
                continuation.resume(returning: reminders.compactMap { reminder in
                    guard includeCompleted || !reminder.isCompleted,
                        let calendar = reminder.calendar, let due = reminder.dueDateComponents,
                        let date = Self.dueDate(due, in: timeZone),
                        interval.start <= date, date < interval.end
                    else { return nil }
                    return AgendaItem(
                        kind: .reminders,
                        id: reminder.calendarItemIdentifier,
                        containerID: calendar.calendarIdentifier,
                        title: reminder.title ?? "",
                        start: due.isDateOnly ? DateText.day(date, in: timeZone) : DateText.timestamp(date, in: timeZone),
                        end: nil,
                        allDay: due.isDateOnly,
                        completed: reminder.isCompleted,
                        occurrence: nil
                    )
                })
            }
        }
        try requireAccess(.reminders)
        return items
    }

    nonisolated static func dueDate(_ due: DateComponents, in timeZone: TimeZone) -> Date? {
        guard due.year != nil, due.month != nil, due.day != nil else { return nil }
        var parts = due
        parts.timeZone = due.isDateOnly ? timeZone : due.timeZone ?? timeZone
        return Calendar(identifier: .gregorian).date(from: parts)
    }
}
