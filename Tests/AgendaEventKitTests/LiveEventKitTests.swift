import AgendaCore
import AgendaEventKit
import Foundation
import Testing

/// Explicitly opt in on a Mac with isolated, writable containers named macagenda-test.
/// Never request access in a test or use a default destination.
@MainActor
struct LiveEventKitTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MACAGENDA_LIVE_TESTS"] == "1"))
    func isolatedRoundTrip() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let calendar = env["MACAGENDA_TEST_CALENDAR_ID"], !calendar.isEmpty,
              let list = env["MACAGENDA_TEST_LIST_ID"], !list.isEmpty else {
            throw CLIError(code: "TEST_CONFIGURATION", message: "Explicit test calendar and list IDs are required.")
        }
        let targets: [(Resource, String)] = [(.event, calendar), (.reminder, list)]
        for (kind, id) in targets {
            let container = try EventKitReader().get(kind.container, id: id, occurrence: nil)
            guard container.title == "macagenda-test", container.id == id, container.writable else {
                throw CLIError(code: "TEST_CONFIGURATION", message: "Both test containers must be writable and named macagenda-test.")
            }
        }
        for (kind, id) in targets {
            try await roundTrip(kind, in: id)
        }
    }

    private func roundTrip(_ kind: Resource, in containerID: String) async throws {
        let title = "macagenda-test-\(UUID().uuidString)"
        var values = ["title": title, "containerID": containerID]
        if kind == .event {
            let day = try DateText.dayInterval(nil, in: .current)
            values["start"] = DateText.day(day.start, in: .current)
            values["end"] = DateText.day(day.end, in: .current)
        }
        let creation = Mutation(kind: kind, action: .create, values: values)
        let saved = try await MutationService.perform(creation, using: EventKitReader())
        guard let id = saved.id else { throw EventKitTestError.unverified }

        // Re-check the exact ID, random title, revision and destination before each change.
        func perform(_ action: Action, patch: [String: String] = [:]) async throws -> MutationResult {
            let current = try EventKitReader().get(kind, id: id, occurrence: nil)
            guard current.id == id, current.title == title, current.containerID == containerID,
                  current.recurring != true else { throw EventKitTestError.unverified }
            let change = Mutation(kind: kind, action: action, id: id, revision: current.revision,
                                  values: patch, confirm: action == .delete)
            return try await MutationService.perform(change, using: EventKitReader())
        }

        do {
            let edited = try await perform(.update, patch: ["notes": "Test note"])
            #expect(edited.verified)
            if kind == .reminder {
                let completed = try await perform(.complete)
                #expect(completed.record?.completed == true)
                let reopened = try await perform(.reopen)
                #expect(reopened.record?.completed == false)
            }
        } catch {
            do { _ = try await perform(.delete) }
            catch { Issue.record("Cleanup failed. Inspect the isolated test container.") }
            throw error
        }
        let removed = try await perform(.delete)
        #expect(removed.verified)
    }
}

private enum EventKitTestError: Error {
    case unverified
}
