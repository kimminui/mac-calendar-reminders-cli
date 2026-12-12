import AgendaCore
import EventKit
import Foundation

extension EventKitReader {
    public func reminders(
        in interval: DateInterval, timeZone: TimeZone, listIDs: [String]?, includeCompleted: Bool
    ) async throws -> [AgendaItem] {
        let items = try await reminderRecords(in: interval, timeZone: timeZone, listIDs: listIDs,
                                              completed: includeCompleted ? nil : false)
        return try items.compactMap { item in
            guard let due = item.due, let list = item.containerID else { return nil }
            var start = due
            if due.count == 19 {
                let components = Calendar(identifier: .gregorian)
                let instant = try Temporal.date(due, in: .gmt)
                var utc = components
                utc.timeZone = .gmt
                let parts = utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: instant)
                guard let local = Self.dueDate(parts, in: timeZone) else { return nil }
                start = DateText.timestamp(local, in: timeZone)
            }
            return AgendaItem(
                kind: .reminders, id: item.id, containerID: list, title: item.title, start: start,
                end: nil, allDay: item.allDay == true, completed: item.completed, occurrence: nil
            )
        }
    }

    func reminderRecords(
        in interval: DateInterval?, timeZone: TimeZone, listIDs: [String]?, completed: Bool?
    ) async throws -> [AgendaRecord] {
        let lists = try selectedCalendars(.reminders, ids: listIDs)
        // Completion predicates filter completion dates rather than due dates.
        let predicate: NSPredicate
        switch completed {
        case false:
            predicate = store.predicateForIncompleteReminders(
                withDueDateStarting: interval?.start.addingTimeInterval(-2 * 86_400),
                ending: interval?.end.addingTimeInterval(2 * 86_400), calendars: lists
            )
        case true:
            predicate = store.predicateForCompletedReminders(withCompletionDateStarting: nil,
                                                              ending: nil, calendars: lists)
        case nil:
            predicate = store.predicateForReminders(in: lists)
        }
        let items = try await TimedRequest<[AgendaRecord]>.run(timeout: .seconds(30)) { finish in
            let token = store.fetchReminders(matching: predicate) { @Sendable reminders in
                do {
                    guard let reminders else { throw CLIError(code: "FETCH_FAILED", message: "Cannot read reminders.") }
                    let records = try reminders.compactMap { reminder -> AgendaRecord? in
                        if let completed, reminder.isCompleted != completed { return nil }
                        if let interval {
                            guard let due = reminder.dueDateComponents, let date = Self.dueDate(due, in: timeZone),
                                  interval.start <= date, date < interval.end else { return nil }
                        }
                        return try Mapping.reminder(reminder, in: timeZone)
                    }
                    finish(.success(records))
                } catch {
                    finish(.failure(CLIError(code: "FETCH_FAILED", message: "Cannot read reminders.")))
                }
            }
            return { [store] in store.cancelFetchRequest(token) }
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
