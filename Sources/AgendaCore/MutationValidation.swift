import Foundation

extension Mutation {
    /// Reject invalid or unrelated flags before even checking the user's permissions.
    mutating func validateInput() throws {
        let fields = Set(values.keys)
        guard fields.isDisjoint(with: clear) else {
            throw invalid("A field cannot be set and cleared in the same request.")
        }
        if let key = idempotencyKey {
            guard action == .create, !blank(key) else {
                throw invalid("Use a nonempty idempotency key only on create.")
            }
        }
        if let revision, blank(revision) { throw invalid("Revision must be nonempty.") }
        if occurrence != nil || scope != nil {
            guard kind == .event, action != .create else {
                throw invalid("Occurrence and scope apply to existing events only.")
            }
            if let occurrence { _ = try Temporal.instant(occurrence) }
            if let scope, scope != "this" && scope != "future" {
                throw invalid("Choose this or future for scope.")
            }
        }
        if action != .create {
            guard let id, !blank(id) else { throw invalid("An existing resource ID is required.") }
        }
        if action != .update, !clear.isEmpty { throw invalid("Only update can clear fields.") }
        guard clear.isSubset(of: clearableFields) else { throw invalid("A field cannot be cleared.") }
        switch action {
        case .create:
            guard id == nil, revision == nil, values["title"] != nil else {
                throw invalid("Create requires a title and cannot target an existing ID or revision.")
            }
            if kind == .event && (values["start"] == nil || values["end"] == nil) {
                throw invalid("Provide an event start and exclusive end.")
            }
            guard fields.isSubset(of: editableFields.union([kind.isContainer ? "sourceID" : "containerID"])) else {
                throw invalid("Unsupported create field.")
            }
        case .update:
            guard fields.isSubset(of: editableFields), !fields.isEmpty || !clear.isEmpty else {
                throw invalid("Supply at least one editable field. Use move to change containers.")
            }
        case .move:
            guard !kind.isContainer, fields == ["containerID"] else {
                throw invalid("Move requires exactly one destination container ID.")
            }
        case .complete, .reopen:
            guard kind == .reminder, fields.isEmpty else {
                throw invalid("Completion changes apply to a reminder ID only.")
            }
        case .delete:
            guard fields.isEmpty else { throw invalid("Delete does not take replacement fields.") }
            guard dryRun || confirm else {
                throw CLIError(code: "CONFIRMATION_REQUIRED", message: "Preview with --dry-run. After approval, use --confirm to delete. " + (cascadeWarning ?? ""))
            }
        }
        guard !values.values.contains(where: blank) else {
            throw invalid("Values must be nonempty. Use an explicit clear to remove a field.")
        }
        if let color = values["color"] {
            guard color.wholeMatch(of: /#[0-9a-fA-F]{6}/) != nil else {
                throw invalid("Use #RRGGBB for color.")
            }
            values["color"] = color.uppercased()
        }
        if let priority = values["priority"], priority.wholeMatch(of: /[0-9]/) == nil {
            throw invalid("Priority must be an integer from 0 to 9.")
        }
        if let flag = values["allDay"], flag != "true" && flag != "false" {
            throw invalid("Use true or false for allDay.")
        }
        if let url = values["url"] {
            guard let parsed = URL(string: url, encodingInvalidCharacters: false),
                  ["https", "http"].contains(parsed.scheme?.lowercased()),
                  let host = parsed.host, !host.isEmpty, parsed.user == nil, parsed.password == nil else {
                throw invalid("Use an absolute HTTP or HTTPS URL without embedded credentials.")
            }
        }
        if let rule = values["recurrence"] { values["recurrence"] = try RepeatRule(rule).text }
        if let alarms = values["alarms"] {
            let entries = alarms.components(separatedBy: ",")
            var seen = Set<String>()
            for entry in entries {
                let canonical: String
                if let seconds = Int32(entry) {
                    guard seconds <= 0 else {
                        throw invalid("Relative alarms must be at or before the start.")
                    }
                    canonical = String(seconds)
                } else {
                    canonical = DateText.timestamp(try Temporal.instant(entry), in: .gmt)
                }
                guard seen.insert(canonical).inserted else { throw invalid("Duplicate alarm.") }
            }
            values["alarms"] = seen.sorted().joined(separator: ",")
        }
        if kind == .reminder, values["timeZone"] != nil,
           !["start", "due"].compactMap({ values[$0] }).contains(where: { !Temporal.isDay($0) }) {
            throw invalid("A reminder time zone requires a supplied timed start or due.")
        }
        let zone = try DateText.zone(values["timeZone"])
        for value in ["start", "end", "due"].compactMap({ values[$0] }) {
            if kind == .event && !Temporal.isDay(value) {
                _ = try Temporal.instant(value)
            } else {
                _ = try Temporal.date(value, in: zone)
            }
        }
        if action == .create { try validateSchedule(against: nil) }
    }

    /// A patch can be individually valid but invalid in combination with unchanged values.
    mutating func validateSchedule(against current: AgendaRecord?) throws {
        let zone = try DateText.zone(values["timeZone"] ?? current?.timeZone)
        switch kind {
        case .calendar, .reminderList: return
        case .event:
            guard ["start", "end", "allDay", "timeZone"].contains(where: touches) else { return }
            guard let start = values["start"] ?? current?.start,
                  let end = values["end"] ?? current?.end else {
                throw invalid("The event needs both a start and an end.")
            }
            let day = Temporal.isDay(start)
            guard day == Temporal.isDay(end), values["allDay"].map({ $0 == String(day) }) ?? true else {
                throw invalid("Use two dates for all-day events or two timestamps for timed events.")
            }
            if day, values["timeZone"] != nil { throw invalid("All-day events use dates without a time zone.") }
            if current?.allDay != day { values["allDay"] = String(day) }
            guard try Temporal.date(start, in: zone) < Temporal.date(end, in: zone) else {
                throw invalid("The exclusive end must be after the start.")
            }
        case .reminder:
            guard ["start", "due", "alarms", "recurrence"].contains(where: touches) else { return }
            let start = clear.contains("start") ? nil : values["start"] ?? current?.start
            let due = clear.contains("due") ? nil : values["due"] ?? current?.due
            if let start, let due {
                let begins = try Temporal.date(start, in: zone)
                let ordered: Bool
                if Temporal.isDay(due) {
                    ordered = try begins < DateText.dayInterval(due, in: zone).end
                } else {
                    ordered = try begins <= Temporal.date(due, in: zone)
                }
                guard ordered else { throw invalid("A reminder cannot start after its due date.") }
            }
            let repeats = values["recurrence"] != nil || (!clear.contains("recurrence") && current?.recurring == true)
            if repeats && due == nil { throw invalid("A repeating reminder needs a due date.") }
            if start == nil && due == nil {
                let alarms = clear.contains("alarms") ? [] : alarmValues ?? current?.alarms ?? []
                guard !alarms.contains(where: { Int($0) != nil }) else {
                    throw invalid("A relative alarm needs a start or due date.")
                }
            }
        }
    }

    var alarmValues: [String]? { values["alarms"]?.components(separatedBy: ",") }
    func touches(_ field: String) -> Bool { values[field] != nil || clear.contains(field) }

    var cascadeWarning: String? {
        guard action == .delete, kind.isContainer else { return nil }
        return "Deleting this container can also delete all items it contains across synced devices."
    }

    private var editableFields: Set<String> {
        switch kind {
        case .calendar, .reminderList: ["title", "color"]
        case .event: ["title", "start", "end", "allDay", "timeZone", "location", "notes", "url", "alarms", "recurrence"]
        case .reminder: ["title", "start", "due", "timeZone", "priority", "notes", "url", "alarms", "recurrence"]
        }
    }

    private var clearableFields: Set<String> {
        switch kind {
        case .calendar, .reminderList: []
        case .event: ["location", "notes", "url", "alarms", "recurrence"]
        case .reminder: ["start", "due", "priority", "notes", "url", "alarms", "recurrence"]
        }
    }

    private func blank(_ value: String) -> Bool {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || value.utf8.contains(0)
    }

    private func invalid(_ message: String) -> CLIError { CLIError(code: "INVALID_ARGUMENT", message: message) }
}
