import Foundation
import Testing
@testable import AgendaCore

@MainActor
struct MutationValidationTests {
    @Test func invalidInputDoesNotReadOrWriteTheStore() async throws {
        let repo = MutationFixture()
        defer { repo.cleanUp() }
        // INVALID_ARGUMENT must win even if permission has been denied.
        repo.access = .denied
        let cases: [Mutation] = [
            .init(kind: .event, action: .create, values: ["title": "test"]),
            .init(kind: .event, action: .create, values: ["title": "x", "start": "2027-01-02", "end": "2027-01-01"]),
            .init(kind: .event, action: .create, values: ["title": "x", "start": "2027-01-02", "end": "2027-01-03T00:00:00Z"]),
            .init(kind: .event, action: .create, values: ["title": "x", "start": "2027-01-02", "end": "2027-01-03", "allDay": "false"]),
            .init(kind: .event, action: .update, id: "e", values: ["start": "2027-01-02T15:00:00"]),
            .init(kind: .event, action: .update, id: "e", scope: "all", values: ["title": "x"]),
            .init(kind: .event, action: .update, id: "e", values: ["title": "\n"]),
            .init(kind: .event, action: .update, id: "e", values: ["alarms": "600"]),
            .init(kind: .event, action: .update, id: "e", values: ["alarms": "0,-0"]),
            .init(kind: .event, action: .update, id: "e", values: ["alarms": "2027-01-02T15:00:00Z,2027-01-02T16:00:00+01:00"]),
            .init(kind: .event, action: .update, id: "e", values: ["url": "file:///etc/hosts"]),
            .init(kind: .event, action: .update, id: "e", values: ["url": "https://user@example.org/"]),
            .init(kind: .reminder, action: .update, id: "r", values: ["url": "javascript:alert(0)"]),
            .init(kind: .reminder, action: .update, id: "r", values: ["priority": "10"]),
            .init(kind: .reminder, action: .update, id: "r", values: ["notes": "x"], clear: ["notes"]),
            .init(kind: .reminder, action: .update, id: "r", clear: ["title"]),
            .init(kind: .reminder, action: .update, id: "r", values: ["timeZone": "Asia/Seoul"]),
            .init(kind: .reminder, action: .create, values: ["title": "R", "recurrence": "weekly"]),
            .init(kind: .reminder, action: .create, values: ["title": "R", "alarms": "-60"]),
            .init(kind: .reminder, action: .complete, id: "r", scope: "this"),
            .init(kind: .reminder, action: .delete, id: " ", confirm: true),
            .init(kind: .reminder, action: .move, id: "r", values: [:]),
            .init(kind: .reminderList, action: .update, id: "desk", values: ["color": "#BAD"]),
            .init(kind: .calendar, action: .create, values: ["title": "x"], idempotencyKey: ""),
            .init(kind: .calendar, action: .update, id: "home", values: ["title": "x"], idempotencyKey: "k"),
            .init(kind: .calendar, action: .update, id: "home"),
            .init(kind: .calendar, action: .update, id: "home", values: ["sourceID": "other"]),
        ]
        for item in cases { try await repo.reject(item, code: "INVALID_ARGUMENT") }
        #expect(repo.writeCount == 0)
        #expect(!FileManager.default.fileExists(atPath: repo.directory.path))
    }

    @Test func inheritedDatesAndAnchorsAreValidatedTogether() async throws {
        let repo = MutationFixture()
        defer { repo.cleanUp() }
        try await repo.reject(Mutation(kind: .event, action: .update, id: "e", values: ["end": "2027-04-03T07:00:00Z"]), code: "INVALID_ARGUMENT")
        try await repo.reject(Mutation(kind: .reminder, action: .update, id: "r", values: ["start": "2027-04-04"]), code: "INVALID_ARGUMENT")
        repo.recordsByID["r"]?.recurring = true
        repo.recordsByID["r"]?.recurrence = "weekly"
        try await repo.reject(Mutation(kind: .reminder, action: .update, id: "r", clear: ["due"]), code: "INVALID_ARGUMENT")
        _ = try await repo.run(Mutation(kind: .reminder, action: .update, id: "r", clear: ["due", "recurrence"]))
        #expect(repo.recordsByID["r"]?.due == nil && repo.recordsByID["r"]?.recurrence == nil)
        #expect(repo.writeCount == 1)
    }

    @Test func dateOnlyFloatingAndInstantRoundTrips() async throws {
        let repo = MutationFixture()
        defer { repo.cleanUp() }
        repo.defaultID = "desk"
        let floating = "2027-04-03T19:00:00"
        let request = Mutation(
            kind: .reminder, action: .create,
            values: ["title": "반납", "due": "2027-04-03", "start": floating,
                     "url": "https://example.com/path", "priority": "1", "alarms": "2027-04-03T10:00:00+09:00"]
        )
        let item = try await repo.run(request)
        #expect(item.record?.start == floating)
        #expect(item.record?.alarms == ["2027-04-03T01:00:00Z"])
        #expect(item.record?.due == "2027-04-03")
        #expect(item.record?.priority == 1)
        let changed = Mutation(kind: .event, action: .update, id: "e", values: ["start": "2027-04-03T22:00:00+09:00"])
        let original = try #require(repo.recordsByID["e"])
        #expect(changed.matches(original))
    }
}
