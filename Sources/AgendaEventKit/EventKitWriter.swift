import AgendaCore
import EventKit
import Foundation

extension EventKitReader: AgendaWriter {
    public func sourceID(for service: Service, preferredID: String?) throws -> String {
        try requireAccess(service)
        let source: EKSource?
        if let preferredID {
            source = store.source(withIdentifier: preferredID)
        } else {
            source = defaultCalendar(service)?.source
        }
        guard let source else {
            throw CLIError(code: "NOT_FOUND", message: "Choose an available source ID for this service.")
        }
        guard source.sourceType != .birthdays, source.sourceType != .subscribed else { throw Self.readOnly }
        // Other providers decide at save time whether this source permits new containers.
        return source.sourceIdentifier
    }

    public func apply(_ change: Mutation, current: AgendaRecord?) throws -> AgendaRecord? {
        guard !change.dryRun, change.action != .delete || change.confirm else {
            throw CLIError(code: "CONFIRMATION_REQUIRED", message: "A preview or unconfirmed deletion cannot be saved.")
        }
        // Do not reuse objects cached during the preview or a previous operation.
        let writer = EventKitReader()
        try writer.requireAccess(change.kind.service)
        do {
            switch change.kind {
            case .calendar, .reminderList: return try writer.writeContainer(change, current: current)
            case .event: return try writer.writeEvent(change, current: current)
            case .reminder: return try writer.writeReminder(change, current: current)
            }
        } catch let error as CLIError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Do not forward NSError.userInfo, which can include personal calendar data.
            throw Self.unknown
        }
    }

    /// Validate the exact object we are about to edit or delete. Resolving its
    /// ID again after this check could pick up a different revision.
    static func validateTarget(_ change: Mutation, current: AgendaRecord?, found: AgendaRecord) throws {
        try Task.checkCancellation()
        guard let current, current.id == change.id, current.kind == change.kind,
              found.id == current.id, found.kind == current.kind else { throw notFound }
        guard found.revision == current.revision,
              change.revision == nil || change.revision == found.revision else { throw conflict }
        guard found.writable, !found.kind.isContainer || found.immutable != true else { throw readOnly }
    }

    private func writeContainer(_ change: Mutation, current: AgendaRecord?) throws -> AgendaRecord? {
        let service = change.kind.service
        let calendar: EKCalendar
        if change.action == .create {
            let id = try sourceID(for: service, preferredID: change.values["sourceID"])
            guard let source = store.source(withIdentifier: id) else { throw Self.notFound }
            calendar = EKCalendar(for: service.entity, eventStore: store)
            calendar.source = source
        } else {
            guard let id = change.id else { throw Self.notFound }
            calendar = try writableContainer(service, id: id)
            let found = try Mapping.container(calendar, service: service, defaultID: defaultCalendar(service)?.calendarIdentifier)
            try Self.validateTarget(change, current: current, found: found)
            if change.action == .delete {
                try requireAccess(service)
                try store.removeCalendar(calendar, commit: true)
                return try verify(change, id: id)
            }
        }
        if let title = change.values["title"] { calendar.title = title }
        if let color = change.values["color"] { calendar.color = try ItemPatch.color(color) }
        try requireAccess(service)
        try store.saveCalendar(calendar, commit: true)
        return try verify(change, id: calendar.calendarIdentifier)
    }

    private func writeReminder(_ change: Mutation, current: AgendaRecord?) throws -> AgendaRecord? {
        let reminder: EKReminder
        if change.action == .create {
            reminder = EKReminder(eventStore: store)
        } else {
            guard let id = change.id, let fetched = store.calendarItem(withIdentifier: id) as? EKReminder,
                  let found = try Mapping.reminder(fetched) else { throw Self.notFound }
            try Self.validateTarget(change, current: current, found: found)
            reminder = fetched
            if change.action == .delete {
                try requireAccess(.reminders)
                try store.remove(reminder, commit: true)
                return try verify(change, id: id)
            }
        }
        if let id = change.values["containerID"] { reminder.calendar = try writableContainer(.reminders, id: id) }
        try ItemPatch.reminder(reminder, change)
        try requireAccess(.reminders)
        try store.save(reminder, commit: true)
        return try verify(change, id: reminder.calendarItemIdentifier)
    }

    private func writeEvent(_ change: Mutation, current: AgendaRecord?) throws -> AgendaRecord? {
        let event: EKEvent
        let span: EKSpan
        if change.action == .create {
            event = EKEvent(eventStore: store)
            span = .thisEvent
        } else {
            guard let id = change.id else { throw Self.notFound }
            event = try resolveEvent(id: id, occurrence: change.occurrence)
            guard let found = try Mapping.event(event) else { throw Self.notFound }
            try Self.validateTarget(change, current: current, found: found)
            span = try Self.span(change, record: found)
            if change.action == .delete {
                try requireAccess(.events)
                try store.remove(event, span: span, commit: true)
                return try verify(change, id: id, occurrence: change.occurrence)
            }
        }
        if let id = change.values["containerID"] { event.calendar = try writableContainer(.events, id: id) }
        try ItemPatch.event(event, change)
        try requireAccess(.events)
        try store.save(event, span: span, commit: true)
        // Moving or detaching an event can change its ID. Only the saved object's
        // identity may be used for verification, never a guessed title match.
        let recurring = event.hasRecurrenceRules || event.isDetached
        let occurrence = recurring ? event.occurrenceDate.map { DateText.timestamp($0, in: .gmt) } : nil
        if recurring && occurrence == nil { throw Self.unknown }
        return try verify(change, id: event.eventIdentifier, occurrence: occurrence)
    }

    static func span(_ change: Mutation, record: AgendaRecord) throws -> EKSpan {
        if record.recurring != true && record.recurrence == nil {
            guard change.occurrence == nil, change.scope == nil else { throw Self.conflict }
            return .thisEvent
        }
        guard let target = record.occurrence, let requested = change.occurrence,
              try Temporal.instant(target) == Temporal.instant(requested),
              let scope = change.scope, scope == "this" || scope == "future" else {
            throw CLIError(code: "SCOPE_REQUIRED", message: "Choose the exact occurrence and this or future.")
        }
        return scope == "this" ? .thisEvent : .futureEvents
    }

    private func writableContainer(_ service: Service, id: String) throws -> EKCalendar {
        guard let calendar = try selectedCalendars(service, ids: [id])?.first else { throw Self.notFound }
        guard calendar.allowsContentModifications else { throw Self.readOnly }
        return calendar
    }

    private func verify(_ change: Mutation, id: String?, occurrence: String? = nil) throws -> AgendaRecord? {
        guard let id, !id.isEmpty else { throw Self.unknown }
        let reader = EventKitReader()
        do {
            if change.action == .delete {
                try reader.requireAccess(change.kind.service)
                let missing: Bool
                switch change.kind {
                case .calendar, .reminderList:
                    missing = reader.store.calendar(withIdentifier: id) == nil
                case .reminder:
                    missing = reader.store.calendarItem(withIdentifier: id) == nil
                case .event:
                    if let occurrence {
                        do {
                            _ = try reader.resolveEvent(id: id, occurrence: occurrence)
                            missing = false
                        } catch let error as CLIError where error.code == "NOT_FOUND" {
                            missing = true
                        }
                    } else {
                        missing = reader.store.event(withIdentifier: id) == nil
                    }
                }
                // A failed conversion, ambiguous lookup or revoked permission
                // cannot be used as evidence of deletion.
                try reader.requireAccess(change.kind.service)
                guard missing else { throw Self.unknown }
                return nil
            }
            let result = try reader.get(change.kind, id: id, occurrence: occurrence)
            guard result.id == id else { throw Self.unknown }
            // MutationService compares every supplied or explicitly cleared field.
            return result
        } catch {
            throw Self.unknown
        }
    }

    static var readOnly: CLIError {
        CLIError(code: "READ_ONLY", message: "The destination or selected record cannot be modified.")
    }

    static var conflict: CLIError {
        CLIError(code: "CONFLICT", message: "The target changed. Fetch a fresh copy before continuing.")
    }

    static var unknown: CLIError {
        CLIError(code: "OUTCOME_UNKNOWN", message: "Cannot confirm the EventKit result. Check it before retrying.")
    }
}
