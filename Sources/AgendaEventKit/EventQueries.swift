import AgendaCore
import EventKit
import Foundation

extension EventKitReader {
    public func events(
        in interval: DateInterval, timeZone: TimeZone, calendarIDs: [String]?
    ) throws -> [AgendaItem] {
        try eventRecords(in: interval, timeZone: timeZone, calendarIDs: calendarIDs).compactMap { item in
            guard let start = item.start, let calendar = item.containerID else { return nil }
            return AgendaItem(
                kind: .events, id: item.id, containerID: calendar, title: item.title, start: start,
                end: item.end, allDay: item.allDay == true, completed: nil, occurrence: item.occurrence
            )
        }
    }

    private struct EventKey: Hashable {
        let calendar: String?
        let id: String
        let occurrence: Date?
    }

    /// Keep predicates strictly below EventKit's four-year truncation limit.
    nonisolated static func windows(_ interval: DateInterval) -> [DateInterval] {
        var windows: [DateInterval] = []
        var start = interval.start
        while start < interval.end {
            let end = min(start.addingTimeInterval(3 * 365 * 86_400), interval.end)
            windows.append(DateInterval(start: start, end: end))
            start = end
        }
        return windows
    }

    func eventRecords(in interval: DateInterval, timeZone: TimeZone, calendarIDs: [String]?) throws -> [AgendaRecord] {
        let calendars = try selectedCalendars(.events, ids: calendarIDs)
        // Floating dates arrive in the system zone. Fetch across the date line
        // when necessary, then filter in the requested zone.
        let padding: TimeInterval = timeZone == .current ? 0 : 2 * 86_400
        let expanded = DateInterval(start: interval.start.addingTimeInterval(-padding),
                                    end: interval.end.addingTimeInterval(padding))
        var result: [AgendaRecord] = []
        var seen: Set<EventKey> = []
        for window in Self.windows(expanded) {
            try requireAccess(.events)
            let predicate = store.predicateForEvents(withStart: window.start, end: window.end, calendars: calendars)
            for event in store.events(matching: predicate) {
                try Task.checkCancellation()
                guard event.status != .canceled, let start = event.startDate, let end = event.endDate else { continue }
                let floating = event.isAllDay || event.timeZone == nil
                let from = floating ? Self.wallTime(start, allDay: event.isAllDay, in: timeZone) : start
                let to = floating ? Self.wallTime(end, allDay: event.isAllDay, in: timeZone) : end
                guard Self.overlaps(from: from, to: to, interval: interval) else { continue }
                let key = EventKey(calendar: event.calendar?.calendarIdentifier,
                                   id: event.eventIdentifier ?? event.calendarItemIdentifier,
                                   occurrence: event.occurrenceDate ?? start)
                guard seen.insert(key).inserted, let record = try Mapping.event(event, in: timeZone) else { continue }
                result.append(record)
            }
        }
        try requireAccess(.events)
        return result
    }

    nonisolated static func overlaps(from: Date, to: Date, interval: DateInterval) -> Bool {
        // A zero-duration event belongs to the day on which it starts.
        from < interval.end && (from == to ? from >= interval.start : to > interval.start)
    }

    func resolveEvent(id: String, occurrence: String?) throws -> EKEvent {
        // A series ID alone can resolve to the first occurrence. Never use
        // that fallback when the caller supplied a particular occurrence.
        let first = store.event(withIdentifier: id)
        guard let occurrence else {
            guard let first, (first.eventIdentifier ?? first.calendarItemIdentifier) == id else { throw Self.notFound }
            return first
        }
        let original = try Temporal.instant(occurrence)
        func matches(_ event: EKEvent) -> Bool {
            (event.eventIdentifier ?? event.calendarItemIdentifier) == id && event.occurrenceDate == original
        }
        if let first, matches(first) { return first }
        let range = store.predicateForEvents(
            withStart: original.addingTimeInterval(-2 * 86_400),
            end: original.addingTimeInterval(2 * 86_400),
            calendars: first?.calendar.map { [$0] }
        )
        let matchesID = store.events(matching: range).filter(matches)
        guard matchesID.count < 2 else { throw Self.conflict }
        guard let event = matchesID.first else { throw Self.notFound }
        return event
    }

    nonisolated static func wallTime(
        _ date: Date, allDay: Bool, from original: TimeZone = .current, in timeZone: TimeZone
    ) -> Date {
        guard timeZone != original else { return date }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = original
        // Some civil days start at 01:00. Preserve only the date for an all-day boundary.
        var fields: Set<Calendar.Component> = [.year, .month, .day]
        if !allDay { fields.formUnion([.hour, .minute, .second]) }
        let parts = calendar.dateComponents(fields, from: date)
        calendar.timeZone = timeZone
        return calendar.date(from: parts) ?? date
    }
}
