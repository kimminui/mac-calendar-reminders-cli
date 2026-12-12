import AgendaCore
import Foundation
import Testing
@testable import MacAgenda

/// Exercise the same command path as main without opening a calendar database.
@MainActor
private final class MockStore: AgendaWriter {
    var writes: [Mutation] = []
    func status(_ service: Service) -> AccessState { .fullAccess }
    func request(_ service: Service) async throws -> AccessState { .fullAccess }
    func containers(_ service: Service) throws -> [ContainerInfo] {
        [.init(id: "a", title: "A", source: "Demo", writable: true, isDefault: true)]
    }
    func sourceID(for service: Service, preferredID: String?) throws -> String { "local" }
    func events(in interval: DateInterval, timeZone: TimeZone, calendarIDs: [String]?) throws -> [AgendaItem] { [] }
    func reminders(in interval: DateInterval, timeZone: TimeZone, listIDs: [String]?,
                   includeCompleted: Bool) async throws -> [AgendaItem] { [] }
    func records(_ kind: Resource, interval: DateInterval?, timeZone: TimeZone,
                 containerIDs: [String]?, completed: Bool?) async throws -> [AgendaRecord] {
        try ["c", "a", "b"].map { try get(kind, id: $0, occurrence: nil) }
    }
    func get(_ kind: Resource, id: String, occurrence: String?) throws -> AgendaRecord {
        var item = AgendaRecord(kind: kind, id: id, title: "Demo", writable: true, revision: "v")
        if kind == .event {
            item.allDay = true
            item.start = "2027-01-02"
            item.end = "2027-01-03"
        }
        if kind == .reminder { item.completed = false }
        return item
    }
    func apply(_ change: Mutation, current: AgendaRecord?) throws -> AgendaRecord? {
        writes.append(change)
        if change.action == .delete { return nil }
        var item = try get(change.kind, id: change.id ?? "new", occurrence: change.occurrence)
        item.sourceID = change.values["sourceID"]
        item.containerID = change.values["containerID"]
        item.title = change.values["title"] ?? "Demo"
        item.priority = change.values["priority"].flatMap(Int.init)
        item.notes = change.values["notes"]
        if change.action == .complete { item.completed = true }
        return item
    }
}

@MainActor
struct CommandTests {
    private func execute(_ command: String, _ args: [String], store: MockStore) async throws -> [String: Any] {
        let spec = try #require(Catalog.commands.first { $0.command == command })
        let input = try Input(spec: spec, arguments: args + ["--json"])
        let path = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer {
            if FileManager.default.fileExists(atPath: path.path) { try? FileManager.default.removeItem(at: path) }
        }
        var results: [Data] = []
        try await input.execute(using: store, journal: WriteJournal(directory: path)) { results.append($0) }
        try #require(results.count == 1)
        let payload = try #require(JSONSerialization.jsonObject(with: results[0]) as? [String: Any])
        #expect(payload["schemaVersion"] as? Int == 1)
        #expect(payload["ok"] as? Bool == true)
        return payload
    }

    @Test func everyCatalogEntryDispatches() async throws {
        let store = MockStore()
        let sample = ["id": "a", "title": "Demo", "start": "2027-01-02", "end": "2027-01-03",
                      "from": "2027-01-02", "to": "2027-01-03", "query": "Demo",
                      "calendar-id": "b", "list-id": "b"]
        for command in Catalog.commands {
            var args: [String] = command.command == "auth request" ? ["events"] : []
            for option in command.options where option.required {
                args += ["--" + option.name, try #require(sample[option.name])]
            }
            if command.command.hasSuffix(" update") { args += ["--title", "Change"] }
            if command.command.hasSuffix(" delete") { args += ["--confirm"] }
            if command.command == "event list" || command.command == "event search" {
                args += ["--date", "2027-01-02"]
            }
            let result = try await execute(command.command, args, store: store)
            #expect(result["data"] != nil)
        }
        #expect(Set(Catalog.commands.map(\.command)).count == 35)
        #expect(store.writes.count == 15) // Already open reminders do not need a write to reopen.
    }

    @Test func paginationAndSelection() async throws {
        let store = MockStore()
        for offset in [0, 1, 2, 3] {
            let json = try await execute("reminder list", [
                "--fields", "id,title", "--limit", "1", "--offset", String(offset),
            ], store: store)
            let page = try #require(json["page"] as? [String: Int])
            #expect(page["total"] == 3)
            #expect(page["nextOffset"] == (offset < 2 ? offset + 1 : nil))
            let rows = try #require(json["data"] as? [[String: String]])
            if offset == 3 { #expect(rows.isEmpty) }
            else { #expect(rows == [["id": ["a", "b", "c"][offset], "title": "Demo"]]) }
        }
        let legacy = try await execute("calendars", [], store: store)
        #expect(legacy["page"] == nil)
        let agenda = try await execute("agenda", ["--only", "events"], store: store)
        #expect((agenda["data"] as? [String: Any])?["sources"] as? [String] == ["events"])
    }

    @Test func jsonNullClearsButOmissionPreserves() async throws {
        let store = MockStore()
        _ = try await execute("reminder update", [
            "--input", #"{"id":"a","notes":null,"priority":5}"#
        ], store: store)
        let patch = try #require(store.writes.first)
        #expect(patch.clear == ["notes"])
        #expect(patch.values == ["priority": "5"])
        let dry = try await execute("calendar delete", ["--id", "a", "--dry-run", "--fields", "id"], store: store)
        let result = try #require(dry["data"] as? [String: Any])
        #expect(result["dryRun"] as? Bool == true)
        #expect(result["verified"] as? Bool == false)
        #expect(result["replayed"] as? Bool == false)
        #expect((result["warnings"] as? [String])?.count == 1)
        #expect(result["record"] == nil)
        #expect(store.writes.count == 1)
    }

    @Test func rejectsInvalidOptionsBeforeWrites() throws {
        let update = try #require(Catalog.commands.first { $0.command == "reminder update" })
        let valid = try Input(spec: update, arguments: ["--input", #"{"id":"a","title":"a:\"b:c\""}"#])
        #expect(valid["title"] == "a:\"b:c\"")
        for text in [#"{"id":"a","priority":true}"#, #"{"id":"a","title":null}"#,
                     #"{"id":"a","id":"b"}"#, #"{"id":"a","\u0069d":"b"}"#,
                     #"{"id":"a","dry-run":true,"dry-run":false}"#,
                     #"{"id":"a","notes":null,"clear":["notes"]}"#, #"{"id":"a","bogus":1}"#] {
            #expect(throws: CLIError.self) { try Input(spec: update, arguments: ["--input", text]) }
        }
        let delete = try #require(Catalog.commands.first { $0.command == "event delete" })
        #expect(throws: CLIError.self) {
            try Input(spec: delete, arguments: ["--input", #"{"id":"a","confirm":true}"#])
        }
    }
}
