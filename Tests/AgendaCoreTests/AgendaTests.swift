import Foundation
import Testing
@testable import AgendaCore

@MainActor
private final class FixtureReader: AgendaReader {
    var access: [Service: AccessState] = [.events: .fullAccess, .reminders: .fullAccess]
    var requested: [Service] = []
    var calendarIDs: [String]?
    var listIDs: [String]?
    var completed = false

    func status(_ service: Service) -> AccessState { access[service] ?? .unknown }
    func request(_ service: Service) async throws -> AccessState {
        Issue.record("A read must not request permissions.")
        return .denied
    }
    func containers(_ service: Service) throws -> [ContainerInfo] { [] }

    func events(in interval: DateInterval, timeZone: TimeZone, calendarIDs: [String]?) throws -> [AgendaItem] {
        requested.append(.events)
        self.calendarIDs = calendarIDs
        return [
            AgendaItem(
                kind: .events, id: "event", containerID: "work", title: "Team meeting",
                start: "2025-11-02T01:45:00-07:00", end: "2025-11-02T01:55:00-07:00",
                allDay: false, completed: nil, occurrence: nil
            )
        ]
    }

    func reminders(
        in interval: DateInterval, timeZone: TimeZone, listIDs: [String]?, includeCompleted: Bool
    ) async throws -> [AgendaItem] {
        requested.append(.reminders)
        self.listIDs = listIDs
        completed = includeCompleted
        return [
            AgendaItem(
                kind: .reminders, id: "later", containerID: "errands", title: "Follow up",
                start: "2025-11-02T01:05:00-08:00", end: nil, allDay: false, completed: false, occurrence: nil
            ),
            AgendaItem(
                kind: .reminders, id: "day", containerID: "errands", title: "책 반납",
                start: "2025-11-02", end: nil, allDay: true, completed: false, occurrence: nil
            ),
        ]
    }
}

@MainActor
struct AgendaTests {
    let date = "2025-11-02"
    let zone = "America/Los_Angeles"

    @Test func mergesInInstantOrderThroughRepeatedHour() async throws {
        let reader = FixtureReader()
        let day = try await DailyAgenda.read(
            from: reader, date: date, zone: zone, calendarIDs: ["work"],
            listIDs: ["errands"], includeCompleted: true
        )
        #expect(day.date == date)
        #expect(day.timeZone == zone)
        #expect(day.sources == [.events, .reminders])
        #expect(day.items.map(\.id) == ["day", "event", "later"])
        #expect(reader.calendarIDs == ["work"])
        #expect(reader.listIDs == ["errands"])
        #expect(reader.completed)
    }

    @Test(arguments: [AccessState.notDetermined, .restricted, .denied, .writeOnly, .unknown])
    func missingSourceFailsBeforeEitherFetch(_ state: AccessState) async throws {
        let reader = FixtureReader()
        reader.access[.reminders] = state
        do {
            _ = try await DailyAgenda.read(from: reader, date: date, zone: zone)
            Issue.record("Missing permission must not look like a free day.")
        } catch let error as CLIError {
            #expect(error.code == "PERMISSION_REQUIRED")
        }
        #expect(reader.requested.isEmpty)
    }

    @Test(arguments: [Service.events, .reminders])
    func singleSourceReadsOnlySelectedService(_ service: Service) async throws {
        let reader = FixtureReader()
        reader.access = [service: .fullAccess]
        let day = try await DailyAgenda.read(from: reader, date: date, zone: zone, only: service)
        #expect(day.sources == [service])
        #expect(reader.requested == [service])
        #expect(!day.items.isEmpty)
        #expect(day.items.allSatisfy { $0.kind == service })
        #expect(!reader.completed)
    }

    @Test func rejectsFilterForExcludedService() async throws {
        let reader = FixtureReader()
        do {
            _ = try await DailyAgenda.read(
                from: reader, date: date, zone: zone, only: .reminders, calendarIDs: ["work"]
            )
            Issue.record("Expected conflicting filters to fail.")
        } catch let error as CLIError {
            #expect(error.code == "INVALID_ARGUMENT")
        }
        #expect(reader.requested.isEmpty)
    }
}
