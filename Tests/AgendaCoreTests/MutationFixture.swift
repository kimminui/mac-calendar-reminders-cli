import Foundation
import Testing
@testable import AgendaCore

/// No EventKit dependencies. Model an account which changes item IDs after moves.
@MainActor
final class MutationFixture: AgendaWriter {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    var journal: WriteJournal { WriteJournal(directory: directory) }
    var recordsByID = [String: AgendaRecord]()
    var defaultID = "home"
    var writeCount = 0
    var access: AccessState = .fullAccess
    var lostResponse = false
    var ignoreTitle = false
    var revokeAccessDuringSave = false

    init() {
        for (id, kind) in [("home", Resource.calendar), ("work", .calendar), ("desk", .reminderList), ("shop", .reminderList)] {
            recordsByID[id] = AgendaRecord(kind: kind, id: id, title: id, writable: true, revision: "0")
        }
        var reminder = AgendaRecord(kind: .reminder, id: "r", title: "Return books", writable: true, revision: "r0")
        reminder.containerID = "desk"
        reminder.priority = 5
        reminder.notes = "East branch"
        reminder.due = "2027-04-03"
        reminder.url = "https://example.org/"
        reminder.completed = false
        recordsByID["r"] = reminder
        var event = AgendaRecord(kind: .event, id: "e", title: "Meeting", writable: true, revision: "e0")
        event.containerID = "home"
        event.allDay = false
        event.start = "2027-04-03T13:00:00Z"
        event.end = "2027-04-03T14:00:00Z"
        recordsByID["e"] = event
    }

    func cleanUp() {
        if FileManager.default.fileExists(atPath: directory.path) {
            do { try FileManager.default.removeItem(at: directory) }
            catch { Issue.record("Could not remove synthetic journal.") }
        }
    }

    func run(_ request: Mutation) async throws -> MutationResult {
        try await MutationService.perform(request, using: self, journal: journal)
    }

    func reject(_ request: Mutation, code: String) async throws {
        do {
            _ = try await run(request)
            Issue.record("Expected rejection with \(code).")
        } catch let error as CLIError {
            #expect(error.code == code)
        }
    }

    func status(_ service: Service) -> AccessState { access }
    func request(_ service: Service) async throws -> AccessState {
        Issue.record("Only explicit auth commands should request access.")
        return .denied
    }
    func containers(_ service: Service) throws -> [ContainerInfo] {
        recordsByID.values.filter { $0.kind.isContainer && $0.kind.service == service }.map {
            ContainerInfo(id: $0.id, title: $0.title, source: "Local", writable: $0.writable, isDefault: $0.id == defaultID)
        }
    }
    func sourceID(for service: Service, preferredID: String?) throws -> String {
        guard preferredID == nil || preferredID == "local" else { throw missing }
        return "local"
    }
    func events(in interval: DateInterval, timeZone: TimeZone, calendarIDs: [String]?) throws -> [AgendaItem] { [] }
    func reminders(
        in interval: DateInterval, timeZone: TimeZone, listIDs: [String]?, includeCompleted: Bool
    ) async throws -> [AgendaItem] { [] }
    func records(_ kind: Resource, interval: DateInterval?, timeZone: TimeZone,
                 containerIDs: [String]?, completed: Bool?) async throws -> [AgendaRecord] { [] }

    private var missing: CLIError { CLIError(code: "NOT_FOUND", message: "No match.") }

    func get(_ kind: Resource, id: String, occurrence: String?) throws -> AgendaRecord {
        guard let item = recordsByID[id], item.kind == kind else { throw missing }
        return item
    }

    func apply(_ change: Mutation, current: AgendaRecord?) throws -> AgendaRecord? {
        writeCount += 1
        if change.action == .delete {
            recordsByID.removeValue(forKey: change.id ?? "")
            return nil
        }
        var item = current ?? AgendaRecord(
            kind: change.kind, id: "item-\(writeCount)", title: "", writable: true, revision: ""
        )
        if change.action == .move {
            recordsByID.removeValue(forKey: item.id)
            item.id = "moved-\(writeCount)"
        }
        let fields = change.values
        if let title = fields["title"], !ignoreTitle { item.title = title }
        item.color = fields["color"] ?? item.color
        item.sourceID = fields["sourceID"] ?? item.sourceID
        item.containerID = fields["containerID"] ?? item.containerID
        item.notes = change.clear.contains("notes") ? nil : (fields["notes"] ?? item.notes)
        item.url = change.clear.contains("url") ? nil : (fields["url"] ?? item.url)
        item.location = change.clear.contains("location") ? nil : (fields["location"] ?? item.location)
        item.start = change.clear.contains("start") ? nil : (fields["start"] ?? item.start)
        item.end = fields["end"] ?? item.end
        item.due = change.clear.contains("due") ? nil : (fields["due"] ?? item.due)
        item.priority = change.clear.contains("priority") ? 0 : (fields["priority"].flatMap(Int.init) ?? item.priority)
        item.recurrence = change.clear.contains("recurrence") ? nil : (fields["recurrence"] ?? item.recurrence)
        item.recurring = item.recurrence != nil
        item.timeZone = fields["timeZone"] ?? item.timeZone
        if let flag = fields["allDay"] { item.allDay = flag == "true" }
        if let alarms = fields["alarms"] { item.alarms = alarms.components(separatedBy: ",").reversed() }
        if change.clear.contains("alarms") { item.alarms = [] }
        if change.action == .complete || change.action == .reopen {
            item.completed = change.action == .complete
            item.completionDate = change.action == .complete ? "2027-04-03T11:00:00Z" : nil
        }
        item.revision = "version-\(writeCount)"
        recordsByID[item.id] = item
        if lostResponse { throw CLIError(code: "OUTCOME_UNKNOWN", message: "Simulated lost response.") }
        if revokeAccessDuringSave { access = .denied }
        return item
    }
}
