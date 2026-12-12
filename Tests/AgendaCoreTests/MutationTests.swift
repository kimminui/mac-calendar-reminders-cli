import Foundation
import Testing
@testable import AgendaCore

@MainActor
struct MutationTests {
    private let create = Mutation(
        kind: .event, action: .create,
        values: ["title": "Review", "start": "2027-04-02", "end": "2027-04-03"],
        idempotencyKey: "synthetic-1"
    )

    @Test func previewNeverWritesOrCreatesReceipts() async throws {
        let repo = MutationFixture()
        defer { repo.cleanUp() }
        var preview = create
        preview.dryRun = true
        let result = try await repo.run(preview)
        #expect(result.id == nil)
        #expect(!result.verified)
        #expect(result.record?.allDay == true)
        #expect(result.record?.containerID == "home")
        let samples = [
            Mutation(kind: .event, action: .update, id: "e", values: ["title": "Draft"], dryRun: true),
            Mutation(kind: .event, action: .move, id: "e", values: ["containerID": "work"], dryRun: true),
            Mutation(kind: .reminder, action: .complete, id: "r", dryRun: true),
            Mutation(kind: .reminder, action: .reopen, id: "r", dryRun: true),
            Mutation(kind: .calendar, action: .delete, id: "home", dryRun: true),
        ]
        for sample in samples {
            let response = try await repo.run(sample)
            #expect(response.dryRun && !response.verified)
            if sample.action == .delete { #expect(response.warnings.first?.contains("delete all") == true) }
        }
        #expect(repo.writeCount == 0)
        #expect(!FileManager.default.fileExists(atPath: repo.directory.path))
    }

    @Test(arguments: [Resource.calendar, .reminderList])
    func containerLifecycle(_ kind: Resource) async throws {
        let repo = MutationFixture()
        defer { repo.cleanUp() }
        let made = try await repo.run(Mutation(kind: kind, action: .create, values: ["title": "Team", "color": "#aa00FF"]))
        let id = try #require(made.id)
        #expect(made.record?.color == "#AA00FF")
        #expect(made.record?.sourceID == "local")
        let renamed = try await repo.run(Mutation(kind: kind, action: .update, id: id, values: ["title": "Group"]))
        #expect(renamed.record?.color == "#AA00FF")
        #expect(renamed.record?.title == "Group")
        try await repo.reject(Mutation(kind: kind, action: .delete, id: id), code: "CONFIRMATION_REQUIRED")
        #expect(repo.writeCount == 2)
        let removed = try await repo.run(Mutation(kind: kind, action: .delete, id: id, confirm: true))
        #expect(removed.verified && removed.record == nil && !removed.warnings.isEmpty)
        #expect(repo.recordsByID[id] == nil)
    }

    @Test func partialReminderUpdateAndIdempotentCompletion() async throws {
        let repo = MutationFixture()
        defer { repo.cleanUp() }
        let update = Mutation(
            kind: .reminder, action: .update, id: "r", revision: "r0",
            values: ["title": "반납", "alarms": "-900,0", "recurrence": "weekly:1"], clear: ["url", "priority"]
        )
        let result = try await repo.run(update)
        #expect(result.record?.notes == "East branch")
        #expect(result.record?.priority == 0)
        #expect(result.record?.url == nil)
        #expect(result.record?.due == "2027-04-03")
        #expect(result.record?.recurrence == "weekly")
        try await repo.reject(update, code: "CONFLICT")
        let complete = Mutation(kind: .reminder, action: .complete, id: "r")
        let done = try await repo.run(complete)
        #expect(done.record?.completionDate != nil)
        _ = try await repo.run(complete)
        let undone = try await repo.run(Mutation(kind: .reminder, action: .reopen, id: "r"))
        #expect(undone.record?.completed == false && undone.record?.completionDate == nil)
        #expect(repo.writeCount == 3)
    }

    @Test func movingItemsReturnsTheNewIdentity() async throws {
        let repo = MutationFixture()
        defer { repo.cleanUp() }
        for (kind, original, target) in [(Resource.reminder, "r", "shop"), (.event, "e", "work")] {
            let moved = try await repo.run(Mutation(kind: kind, action: .move, id: original, values: ["containerID": target]))
            #expect(moved.id != original)
            #expect(moved.record?.containerID == target)
            #expect(repo.recordsByID[original] == nil)
            let deleted = try await repo.run(Mutation(kind: kind, action: .delete, id: moved.id, confirm: true))
            #expect(deleted.verified)
        }
    }

    @Test func guardsAndOccurrenceMatching() async throws {
        let repo = MutationFixture()
        defer { repo.cleanUp() }
        repo.recordsByID["e"]?.recurring = true
        repo.recordsByID["e"]?.occurrence = "2027-04-03T13:00:00Z"
        var request = Mutation(kind: .event, action: .update, id: "e", values: ["location": "Library"])
        try await repo.reject(request, code: "SCOPE_REQUIRED")
        request.scope = "this"
        try await repo.reject(request, code: "SCOPE_REQUIRED")
        request.occurrence = "2027-04-10T13:00:00Z"
        try await repo.reject(request, code: "CONFLICT")
        request.occurrence = "2027-04-03T22:00:00+09:00"
        request.values["recurrence"] = "weekly:2:4"
        try await repo.reject(request, code: "INVALID_ARGUMENT")
        request.scope = "future"
        let response = try await repo.run(request)
        #expect(response.verified && !response.warnings.isEmpty)
        #expect(repo.writeCount == 1)
        repo.recordsByID["e"]?.recurrence = "custom"
        try await repo.reject(request, code: "UNSUPPORTED_FEATURE")
        repo.recordsByID["e"]?.alarms = ["custom"]
        request.values = ["alarms": "0"]
        try await repo.reject(request, code: "UNSUPPORTED_FEATURE")
    }

    @Test func protectReadOnlyAndInaccessibleTargets() async throws {
        let repo = MutationFixture()
        defer { repo.cleanUp() }
        repo.access = .writeOnly
        try await repo.reject(create, code: "PERMISSION_REQUIRED")
        repo.access = .fullAccess
        repo.recordsByID["home"]?.writable = false
        try await repo.reject(create, code: "READ_ONLY")
        repo.recordsByID["home"]?.writable = true
        repo.recordsByID["home"]?.immutable = true
        try await repo.reject(Mutation(kind: .calendar, action: .delete, id: "home", confirm: true), code: "READ_ONLY")
        repo.recordsByID["shop"]?.writable = false
        try await repo.reject(Mutation(kind: .reminder, action: .move, id: "r", values: ["containerID": "shop"]), code: "READ_ONLY")
        repo.recordsByID["r"]?.writable = false
        try await repo.reject(Mutation(kind: .reminder, action: .complete, id: "r"), code: "READ_ONLY")
        repo.defaultID = "missing"
        try await repo.reject(create, code: "NOT_FOUND")
        #expect(repo.writeCount == 0)
    }

    @Test func replayAcrossJournalInstancesDoesNotFollowNewDefaults() async throws {
        let repo = MutationFixture()
        defer { repo.cleanUp() }
        let first = try await repo.run(create)
        repo.defaultID = "work"
        let second = try await repo.run(create)
        #expect(first.id == second.id && second.replayed)
        #expect(second.record?.containerID == "home")
        var differing = create
        differing.values["title"] = "Changed"
        try await repo.reject(differing, code: "IDEMPOTENCY_CONFLICT")
        let id = try #require(first.id)
        repo.recordsByID[id] = nil
        try await repo.reject(create, code: "OUTCOME_UNKNOWN")
        #expect(repo.writeCount == 1)
    }

    @Test(arguments: ["dropped", "mismatch", "permissions"])
    func uncertainSaveNeverRetriesAutomatically(_ condition: String) async throws {
        let repo = MutationFixture()
        defer { repo.cleanUp() }
        repo.lostResponse = condition == "dropped"
        repo.ignoreTitle = condition == "mismatch"
        repo.revokeAccessDuringSave = condition == "permissions"
        try await repo.reject(create, code: "OUTCOME_UNKNOWN")
        repo.access = .fullAccess
        try await repo.reject(create, code: "OUTCOME_UNKNOWN")
        #expect(repo.writeCount == 1)
    }
}
