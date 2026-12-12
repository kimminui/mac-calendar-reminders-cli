import Foundation
import Testing
@testable import AgendaCore

@MainActor
private final class QueryStore: RecordReader {
    var rows: [AgendaRecord] = []
    var access: AccessState = .fullAccess
    func status(_ service: Service) -> AccessState { access }
    func request(_ service: Service) async throws -> AccessState { throw Failure.unexpected }
    func containers(_ service: Service) throws -> [ContainerInfo] { throw Failure.unexpected }
    func events(in interval: DateInterval, timeZone: TimeZone, calendarIDs: [String]?) throws -> [AgendaItem] {
        throw Failure.unexpected
    }
    func reminders(in interval: DateInterval, timeZone: TimeZone, listIDs: [String]?,
                   includeCompleted: Bool) async throws -> [AgendaItem] { throw Failure.unexpected }
    func get(_ kind: Resource, id: String, occurrence: String?) throws -> AgendaRecord { throw Failure.unexpected }
    func records(_ kind: Resource, interval: DateInterval?, timeZone: TimeZone,
                 containerIDs: [String]?, completed: Bool?) async throws -> [AgendaRecord] { rows }
    enum Failure: Error { case unexpected }
}

struct TemporalTests {
    @Test func instantsAndRules() throws {
        #expect(try Temporal.instant("2026-01-01T09:00:00+09:00") == Temporal.instant("2026-01-01T00:00:00Z"))
        for value in ["2025-02-29T00:00:00Z", "2026-11-01T01:30:00", "2026-01-01T24:00:00Z",
                      "2026-01-01T12:00:00+14:01", "2026-01-01T12:60:00Z"] {
            #expect(throws: CLIError.self) { try Temporal.instant(value) }
        }
        let tz = try DateText.zone("America/Los_Angeles")
        #expect(throws: CLIError.self) { try Temporal.date("2025-03-09T02:30:00", in: tz) }
        #expect(throws: CLIError.self) { try Temporal.date("2025-11-02T01:30:00", in: tz) }
        #expect(try RepeatRule("weekly:1").text == "weekly")
        #expect(try RepeatRule("monthly:3:6").text == "monthly:3:6")
        for invalid in ["weekly:0", "yearly::1", "daily:-1", "daily:1:0", "custom", "weekly:1:3:1"] {
            #expect(throws: CLIError.self) { try RepeatRule(invalid) }
        }
    }
}

@MainActor
struct QueryTests {
    @Test func storedFloatingRemindersSurviveClockChanges() async throws {
        let store = QueryStore()
        var query = RecordQuery()
        query.zone = "America/New_York"
        let times = ["2026-11-01T01:30:00", "2026-03-08T02:30:00", "2026-03-08T03:00:00-04:00"]
        store.rows = times.enumerated().map { index, due in
            var row = AgendaRecord(kind: .reminder, id: String(index), title: "Task", writable: true, revision: "v")
            row.due = due
            return row
        }
        let rows = try await query.read(.reminder, using: store)
        #expect(rows.compactMap(\.due) == [times[2], times[1], times[0]])
        let zone = try DateText.zone(query.zone)
        #expect(try Temporal.storedDate(times[0], in: zone) == Temporal.instant("2026-11-01T05:30:00Z"))
        #expect(try Temporal.storedDate(times[1], in: zone) == Temporal.instant("2026-03-08T07:30:00Z"))
        for raw in times.prefix(2) {
            #expect(throws: CLIError.self) { try Temporal.date(raw, in: zone) }
        }
    }

    @Test func remindersByStatusPeriodAndKeyword() async throws {
        let store = QueryStore()
        let now = try Temporal.instant("2026-06-02T03:00:00Z")
        var query = RecordQuery()
        query.zone = "Asia/Seoul"
        store.rows = ["2026-06-02", "2026-06-01", nil, "2026-06-02T11:59:59", "2026-06-02"].enumerated().map { n, due in
            var row = AgendaRecord(kind: .reminder, id: String(n), title: "Task", writable: true, revision: "v")
            row.completed = n == 4
            row.due = due
            if n == 3 { row.notes = "Café" }
            return row
        }
        for (status, ids) in [(ReminderStatus.all, ["1","0","4","3","2"]), (.completed, ["4"]),
                              (.incomplete, ["1","0","3","2"]), (.overdue, ["1","3"]), (.undated, ["2"])] {
            query.status = status
            let rows = try await query.read(.reminder, using: store, now: now)
            #expect(rows.map(\.id) == ids)
        }
        query.status = .all
        query.from = "2026-06-02"
        query.to = "2026-06-03"
        query.keyword = "CAFE"
        let matches = try await query.read(.reminder, using: store, now: now)
        #expect(matches.map(\.id) == ["3"])
    }

    @Test func conflictBoundariesAndFreeTime() async throws {
        let store = QueryStore()
        store.rows = ["busy","free","tentative","unavailable","busy"].enumerated().map { n, value in
            var item = AgendaRecord(kind: .event, id: String(n), title: "Event", writable: true, revision: "v")
            item.start = "2026-03-01T10:00:00Z"
            item.end = n == 4 ? "2026-03-01T11:00:00Z" : "2026-03-01T11:30:00Z"
            item.availability = value
            return item
        }
        var query = RecordQuery()
        query.conflicts = true
        query.from = "2026-03-01T11:00:00Z"
        query.to = "2026-03-01T12:00:00Z"
        query.excludeID = "2"
        let items = try await query.read(.event, using: store)
        #expect(items.map(\.id) == ["0","3"])
        query.to = nil
        #expect(throws: CLIError.self) { try query.interval(for: .event, in: .gmt, now: Date()) }
    }
}
