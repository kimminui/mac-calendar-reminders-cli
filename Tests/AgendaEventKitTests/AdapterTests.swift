import AgendaCore
import EventKit
import Foundation
import Testing
@testable import AgendaEventKit

@MainActor
struct AdapterTests {
    @Test func windowsAndExclusiveEnd() throws {
        let lower = try Temporal.instant("2010-01-01T00:00:00Z")
        let upper = try Temporal.instant("2025-01-01T00:00:00Z")
        let interval = DateInterval(start: lower, end: upper)
        let windows = EventKitReader.windows(interval)
        #expect(windows.first?.start == lower)
        #expect(windows.last?.end == upper)
        #expect(windows.allSatisfy { $0.duration < 4 * 365 * 86_400 })
        for (before, after) in zip(windows, windows.dropFirst()) { #expect(before.end == after.start) }
        #expect(!EventKitReader.overlaps(from: lower.addingTimeInterval(-30), to: lower, interval: interval))
        #expect(!EventKitReader.overlaps(from: upper, to: upper.addingTimeInterval(30), interval: interval))
        #expect(EventKitReader.overlaps(from: lower, to: lower, interval: interval))
        #expect(EventKitReader.overlaps(from: lower.addingTimeInterval(-30), to: upper, interval: interval))
    }

    @Test func repeatRuleAndAlarmRoundTrips() throws {
        for text in ["weekly:3:9", "monthly", "yearly:2", "daily:1:5"] {
            let rule = try ItemPatch.rule(text)
            #expect(Mapping.rule(rule) == text)
        }
        let custom = EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: EKRecurrenceEnd(end: Date()))
        #expect(Mapping.rule(custom) == "custom")
        for text in ["-600", "0", "2028-01-02T10:00:00Z"] {
            let alarm = try ItemPatch.alarm(text)
            #expect(Mapping.alarm(alarm) == text)
        }
        #expect(throws: CLIError.self) { try ItemPatch.alarm("600") }
        #expect(throws: CLIError.self) { try ItemPatch.rule("daily:0:1") }
    }

    @Test func multipleRulesCannotBeEditedAsASingleRule() throws {
        let first = try ItemPatch.rule("daily")
        let second = try ItemPatch.rule("weekly:2")
        #expect(Mapping.recurrence(nil) == nil)
        #expect(Mapping.recurrence([]) == nil)
        #expect(Mapping.recurrence([first]) == "daily")
        #expect(Mapping.recurrence([first, second]) == "custom")
    }

    @Test func reminderRoundTripsPreserveDateSemantics() throws {
        let day = try ItemPatch.components("2027-07-15", zone: "America/Los_Angeles")
        #expect(day.calendar?.identifier == .gregorian)
        #expect(day.timeZone == nil)
        #expect(day.hour == nil)
        #expect(Mapping.dateText(day, in: .gmt) == "2027-07-15")
        let floating = try ItemPatch.components("2027-07-15T12:00:00", zone: nil)
        #expect(floating.timeZone == nil)
        #expect(Mapping.dateText(floating, in: .gmt) == "2027-07-15T12:00:00")
        let absolute = try ItemPatch.components("2027-07-15T10:00:00Z", zone: "Asia/Seoul")
        #expect(Mapping.dateText(absolute) == "2027-07-15T19:00:00+09:00")
    }

    @Test func explicitScopeAndExactOccurrence() throws {
        let stamp = "2027-07-15T19:00:00+09:00"
        var item = AgendaRecord(kind: .event, id: "series", title: "Demo", writable: true, revision: "0")
        var mutation = Mutation(kind: .event, action: .update, id: "series")
        #expect(try EventKitReader.span(mutation, record: item) == .thisEvent)
        item.recurring = true
        item.occurrence = stamp
        #expect(throws: CLIError.self) { try EventKitReader.span(mutation, record: item) }
        mutation.scope = "future"
        mutation.occurrence = "2027-07-15T09:00:00Z"
        #expect(throws: CLIError.self) { try EventKitReader.span(mutation, record: item) }
        mutation.occurrence = "2027-07-15T10:00:00Z"
        #expect(try EventKitReader.span(mutation, record: item) == .futureEvents)
        mutation.scope = "this"
        #expect(try EventKitReader.span(mutation, record: item) == .thisEvent)
    }

    @Test func refusesUnconfirmedWritesWithoutOpeningEventStore() throws {
        let reader = EventKitReader()
        let preview = Mutation(kind: .event, action: .create, values: ["title": "Demo"], dryRun: true)
        let deletion = Mutation(kind: .reminder, action: .delete, id: "fake")
        #expect(throws: CLIError.self) { try reader.apply(preview, current: nil) }
        #expect(throws: CLIError.self) { try reader.apply(deletion, current: nil) }
    }

    @Test func revisionDependsOnFieldsAndModificationTime() throws {
        let initial = AgendaRecord(kind: .event, id: "one", title: "Fixture", writable: true, revision: "")
        var changed = initial
        changed.location = "Office"
        let fingerprint = try Mapping.revision(initial)
        #expect(try Mapping.revision(initial) == fingerprint)
        #expect(try Mapping.revision(changed) != fingerprint)
        #expect(try Mapping.revision(initial, modified: Date(timeIntervalSince1970: 1)) != fingerprint)
    }

    @Test(arguments: Resource.allCases)
    func exactWriteTargetIsRechecked(_ kind: Resource) throws {
        let before = AgendaRecord(kind: kind, id: "target", title: "Fixture", writable: true, revision: "1")
        var request = Mutation(kind: kind, action: .delete, id: before.id, confirm: true)
        try EventKitReader.validateTarget(request, current: before, found: before)
        var changed = before
        changed.revision = "2"
        #expect(throws: EventKitReader.conflict) {
            try EventKitReader.validateTarget(request, current: before, found: changed)
        }
        changed = before
        changed.id = "other"
        #expect(throws: EventKitReader.notFound) {
            try EventKitReader.validateTarget(request, current: before, found: changed)
        }
        changed = before
        if kind.isContainer { changed.immutable = true }
        else { changed.writable = false }
        #expect(throws: EventKitReader.readOnly) {
            try EventKitReader.validateTarget(request, current: before, found: changed)
        }
        request.revision = "stale"
        #expect(throws: EventKitReader.conflict) {
            try EventKitReader.validateTarget(request, current: before, found: before)
        }
    }

    @Test func cancelledDeletionStopsAfterResolution() async throws {
        let before = AgendaRecord(kind: .reminder, id: "target", title: "Fixture", writable: true, revision: "1")
        let request = Mutation(kind: .reminder, action: .delete, id: before.id, confirm: true)
        let task = Task { @MainActor in
            try EventKitReader.validateTarget(request, current: before, found: before)
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    // The following objects have no calendar and are never fetched or saved.
    @Test func patchUnsavedEventPreservesOmittedDates() throws {
        let store = EKEventStore()
        let event = EKEvent(eventStore: store)
        try ItemPatch.event(event, Mutation(kind: .event, action: .create, values: [
            "title": "Demo", "start": "2027-01-01", "end": "2027-01-03", "allDay": "true",
            "location": "Office", "notes": "Text", "url": "https://example.org",
        ]))
        #expect(event.isAllDay)
        let savedEnd = event.endDate
        try ItemPatch.event(event, Mutation(kind: .event, action: .update, values: ["title": "New"],
                                            clear: ["location", "url"]))
        #expect(event.title == "New")
        #expect(event.location == nil)
        #expect(event.url == nil)
        #expect(event.endDate == savedEnd)
        #expect(event.notes == "Text")
    }

    @Test func editingOneEndpointRetainsNamedZone() throws {
        let store = EKEventStore()
        let event = EKEvent(eventStore: store)
        try ItemPatch.event(event, Mutation(kind: .event, action: .create, values: [
            "start": "2027-06-15T10:00:00Z", "end": "2027-06-15T11:00:00Z",
            "timeZone": "America/Los_Angeles",
        ]))
        let end = event.endDate
        try ItemPatch.event(event, Mutation(kind: .event, action: .update, values: [
            "start": "2027-06-15T10:30:00Z", "allDay": "false"
        ]))
        #expect(event.timeZone?.identifier == "America/Los_Angeles")
        #expect(event.endDate == end)
        #expect(try event.startDate == Temporal.instant("2027-06-15T10:30:00Z"))
    }

    @Test func patchUnsavedReminderClearsOnlySelectedFields() throws {
        let store = EKEventStore()
        let reminder = EKReminder(eventStore: store)
        try ItemPatch.reminder(reminder, Mutation(kind: .reminder, action: .create, values: [
            "title": "Demo", "due": "2027-07-15", "notes": "Details", "priority": "3",
        ]))
        #expect(reminder.priority == 3)
        try ItemPatch.reminder(reminder, Mutation(kind: .reminder, action: .update, clear: ["priority", "due"]))
        #expect(reminder.dueDateComponents == nil)
        #expect(reminder.priority == 0)
        #expect(reminder.notes == "Details")
        #expect(reminder.title == "Demo")
    }
}
