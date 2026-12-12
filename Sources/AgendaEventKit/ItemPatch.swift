import AgendaCore
import AppKit
import EventKit
import Foundation

/// Change only explicitly selected fields. Opaque provider metadata stays on the original object.
enum ItemPatch {
    static func color(_ value: String) throws -> NSColor {
        guard value.count == 7, value.first == "#", let rgb = UInt32(value.dropFirst(), radix: 16) else {
            throw CLIError(code: "INVALID_ARGUMENT", message: "Use a hexadecimal #RRGGBB color.")
        }
        return NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                       blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    static func alarm(_ value: String) throws -> EKAlarm {
        if let offset = Int32(value), offset <= 0 { return EKAlarm(relativeOffset: TimeInterval(offset)) }
        return EKAlarm(absoluteDate: try Temporal.instant(value))
    }

    static func rule(_ value: String) throws -> EKRecurrenceRule {
        let spec = try RepeatRule(value)
        let frequency: EKRecurrenceFrequency
        switch spec.frequency {
        case "daily": frequency = .daily
        case "weekly": frequency = .weekly
        case "monthly": frequency = .monthly
        case "yearly": frequency = .yearly
        default: throw CLIError(code: "INVALID_ARGUMENT", message: "Unknown recurrence frequency.")
        }
        return EKRecurrenceRule(recurrenceWith: frequency, interval: spec.interval,
                                end: spec.count.map { EKRecurrenceEnd(occurrenceCount: $0) })
    }

    private static func common(_ item: EKCalendarItem, _ change: Mutation) throws {
        let values = change.values
        if let title = values["title"] { item.title = title }
        if values["notes"] != nil || change.clear.contains("notes") { item.notes = values["notes"] }
        if let url = values["url"] {
            guard let parsed = URL(string: url, encodingInvalidCharacters: false) else {
                throw CLIError(code: "INVALID_ARGUMENT", message: "Invalid URL.")
            }
            item.url = parsed
        }
        if change.clear.contains("url") { item.url = nil }
        if let alarms = values["alarms"] { item.alarms = try alarms.components(separatedBy: ",").map(alarm) }
        if change.clear.contains("alarms") { item.alarms = nil }
        if let text = values["recurrence"] { item.recurrenceRules = [try rule(text)] }
        if change.clear.contains("recurrence") { item.recurrenceRules = nil }
    }

    static func event(_ event: EKEvent, _ change: Mutation) throws {
        let values = change.values
        if values["location"] != nil || change.clear.contains("location") { event.location = values["location"] }
        let wasAllDay = event.isAllDay
        let previousStart = event.startDate
        let previousEnd = event.endDate
        if let allDay = values["allDay"], (allDay == "true") != wasAllDay {
            event.isAllDay = allDay == "true"
        }
        if event.isAllDay {
            if !wasAllDay { event.timeZone = nil }
        } else if let zone = values["timeZone"] {
            event.timeZone = try DateText.zone(zone)
        } else if let start = values["start"], change.action == .create || wasAllDay {
            // Editing a time on an existing timed event must retain its named time zone.
            event.timeZone = try Temporal.offsetZone(start)
        }
        if let start = values["start"] {
            event.startDate = try Temporal.date(start, in: .current)
        } else if let previousStart, event.startDate != previousStart {
            event.startDate = previousStart
        }
        if let end = values["end"] {
            event.endDate = try Temporal.date(end, in: .current)
        } else if let previousEnd, event.endDate != previousEnd {
            event.endDate = previousEnd
        }
        try common(event, change)
    }

    static func components(_ value: String, zone: String?) throws -> DateComponents {
        // EventKit raises an exception if the components' calendar isn't Gregorian.
        var calendar = Calendar(identifier: .gregorian)
        let dateOnly = Temporal.isDay(value)
        let floating = value.count == 19 && zone == nil
        let target: TimeZone
        if dateOnly || floating { target = .gmt }
        else if let zone { target = try DateText.zone(zone) }
        else { target = try Temporal.offsetZone(value) }
        calendar.timeZone = target
        let instant = try Temporal.date(value, in: target)
        var fields: Set<Calendar.Component> = [.year, .month, .day]
        if !dateOnly { fields.formUnion([.hour, .minute, .second]) }
        var parts = calendar.dateComponents(fields, from: instant)
        parts.calendar = calendar
        parts.timeZone = dateOnly || floating ? nil : target
        return parts
    }

    static func reminder(_ reminder: EKReminder, _ change: Mutation) throws {
        let values = change.values
        if let start = values["start"] { reminder.startDateComponents = try components(start, zone: values["timeZone"]) }
        if let due = values["due"] { reminder.dueDateComponents = try components(due, zone: values["timeZone"]) }
        if change.clear.contains("start") { reminder.startDateComponents = nil }
        if change.clear.contains("due") { reminder.dueDateComponents = nil }
        if let text = values["priority"], let priority = Int(text) { reminder.priority = priority }
        if change.clear.contains("priority") { reminder.priority = 0 }
        if change.action == .complete { reminder.isCompleted = true }
        if change.action == .reopen { reminder.isCompleted = false }
        try common(reminder, change)
    }
}
