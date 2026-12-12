import AgendaCore
import AppKit
import CryptoKit
import EventKit
import Foundation

/// Convert EventKit objects on the executor that receives them. Only value types escape.
enum Mapping {
    static func container(_ calendar: EKCalendar, service: Service, defaultID: String?) throws -> AgendaRecord {
        var record = AgendaRecord(kind: service.container, id: calendar.calendarIdentifier, title: calendar.title,
                                  writable: calendar.allowsContentModifications, revision: "")
        record.immutable = calendar.isImmutable
        record.source = calendar.source?.title
        record.sourceID = calendar.source?.sourceIdentifier
        record.isDefault = calendar.calendarIdentifier == defaultID
        if let color = calendar.color?.usingColorSpace(.sRGB) {
            record.color = String(format: "#%02X%02X%02X", byte(color.redComponent), byte(color.greenComponent),
                                  byte(color.blueComponent))
        }
        record.revision = try revision(record)
        return record
    }

    private static func byte(_ component: CGFloat) -> Int {
        Int((min(1, max(0, component)) * 255).rounded())
    }

    private static func item(_ item: EKCalendarItem, kind: Resource, id: String) -> AgendaRecord? {
        guard let calendar = item.calendar else { return nil }
        var result = AgendaRecord(kind: kind, id: id, title: item.title ?? "",
                                  writable: calendar.allowsContentModifications, revision: "")
        result.containerID = calendar.calendarIdentifier
        result.notes = item.notes
        result.url = item.url?.absoluteString
        result.alarms = item.alarms?.map(alarm).sorted()
        result.recurrence = recurrence(item.recurrenceRules)
        result.recurring = item.hasRecurrenceRules
        return result
    }

    /// Hash a native representation before any caller-selected display-zone conversion.
    static func revision(_ record: AgendaRecord, modified: Date? = nil) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var digest = SHA256()
        digest.update(data: try encoder.encode(record))
        if let modified { digest.update(data: try encoder.encode(modified)) }
        return Data(digest.finalize()).base64EncodedString()
    }

    static func event(_ event: EKEvent, in displayZone: TimeZone? = nil) throws -> AgendaRecord? {
        guard let start = event.startDate, let end = event.endDate,
              var record = item(event, kind: .event, id: event.eventIdentifier ?? event.calendarItemIdentifier)
        else { return nil }
        let nativeZone = event.timeZone ?? .current
        record.start = event.isAllDay ? DateText.day(start, in: .current) : DateText.timestamp(start, in: nativeZone)
        record.end = event.isAllDay ? DateText.day(end, in: .current) : DateText.timestamp(end, in: nativeZone)
        record.timeZone = event.timeZone?.identifier
        record.allDay = event.isAllDay
        record.location = event.location
        record.recurring = event.hasRecurrenceRules || event.isDetached
        if record.recurring == true {
            record.occurrence = event.occurrenceDate.map { DateText.timestamp($0, in: .gmt) }
        }
        switch event.availability {
        case .busy: record.availability = "busy"
        case .free: record.availability = "free"
        case .tentative: record.availability = "tentative"
        case .unavailable: record.availability = "unavailable"
        default: record.availability = "unsupported"
        }
        record.revision = try revision(record, modified: event.lastModifiedDate)
        if let displayZone, !event.isAllDay {
            let from = event.timeZone == nil ? EventKitReader.wallTime(start, allDay: false, in: displayZone) : start
            let to = event.timeZone == nil ? EventKitReader.wallTime(end, allDay: false, in: displayZone) : end
            record.start = DateText.timestamp(from, in: displayZone)
            record.end = DateText.timestamp(to, in: displayZone)
        }
        return record
    }

    static func reminder(_ reminder: EKReminder, in displayZone: TimeZone? = nil) throws -> AgendaRecord? {
        guard var record = item(reminder, kind: .reminder, id: reminder.calendarItemIdentifier) else { return nil }
        let due = reminder.dueDateComponents
        let start = reminder.startDateComponents
        record.timeZone = due?.timeZone?.identifier ?? start?.timeZone?.identifier
        record.due = due.flatMap { dateText($0) }
        record.start = start.flatMap { dateText($0) }
        record.allDay = due?.isDateOnly
        record.priority = reminder.priority
        record.completed = reminder.isCompleted
        record.completionDate = reminder.completionDate.map { DateText.timestamp($0, in: .gmt) }
        record.revision = try revision(record, modified: reminder.lastModifiedDate)
        if let displayZone {
            record.due = due.flatMap { dateText($0, in: displayZone) }
            record.start = start.flatMap { dateText($0, in: displayZone) }
        }
        return record
    }

    static func dateText(_ parts: DateComponents, in displayZone: TimeZone? = nil) -> String? {
        let zone = displayZone ?? parts.timeZone ?? .gmt
        guard let date = EventKitReader.dueDate(parts, in: zone) else { return nil }
        if parts.isDateOnly { return DateText.day(date, in: zone) }
        if parts.timeZone == nil {
            let floating = EventKitReader.dueDate(parts, in: .gmt) ?? date
            return String(DateText.timestamp(floating, in: .gmt).prefix(19))
        }
        return DateText.timestamp(date, in: zone)
    }

    static func alarm(_ alarm: EKAlarm) -> String {
        guard alarm.type == .display, alarm.structuredLocation == nil, alarm.proximity == .none else { return "custom" }
        if let date = alarm.absoluteDate { return DateText.timestamp(date, in: .gmt) }
        guard let offset = Int(exactly: alarm.relativeOffset) else { return "custom" }
        return String(offset)
    }

    /// A change to recurrence replaces the whole array. Never present part of
    /// a provider's rule set as a single editable rule.
    static func recurrence(_ rules: [EKRecurrenceRule]?) -> String? {
        guard let rules, let first = rules.first else { return nil }
        return rules.count == 1 ? rule(first) : "custom"
    }

    static func rule(_ rule: EKRecurrenceRule) -> String {
        guard rule.daysOfTheWeek?.isEmpty != false, rule.daysOfTheMonth?.isEmpty != false,
              rule.daysOfTheYear?.isEmpty != false, rule.monthsOfTheYear?.isEmpty != false,
              rule.weeksOfTheYear?.isEmpty != false, rule.setPositions?.isEmpty != false,
              rule.recurrenceEnd?.endDate == nil else { return "custom" }
        let name: String
        switch rule.frequency {
        case .daily: name = "daily"
        case .weekly: name = "weekly"
        case .monthly: name = "monthly"
        case .yearly: name = "yearly"
        @unknown default: return "custom"
        }
        if let count = rule.recurrenceEnd?.occurrenceCount, count > 0 {
            return "\(name):\(rule.interval):\(count)"
        }
        return rule.interval == 1 ? name : "\(name):\(rule.interval)"
    }
}

extension DateComponents {
    var isDateOnly: Bool { hour == nil && minute == nil && second == nil }
}
