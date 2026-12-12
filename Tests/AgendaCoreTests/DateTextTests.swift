import Foundation
import Testing
@testable import AgendaCore

struct DateTextTests {
    @Test func timeZoneSelection() throws {
        #expect(try DateText.zone(nil) == .current)
        #expect(try DateText.zone("Asia/Seoul").identifier == "Asia/Seoul")
        #expect(throws: CLIError.self) { try DateText.zone("Not/A_Zone") }
    }

    @Test func todayUsesRequestedTimeZone() throws {
        let now = Date(timeIntervalSince1970: 0)
        let zone = try DateText.zone("America/Los_Angeles")
        let range = try DateText.dayInterval(nil, in: zone, now: now)
        #expect(DateText.day(range.start, in: zone) == "1969-12-31")
        #expect(DateText.timestamp(range.end, in: zone) == "1970-01-01T00:00:00-08:00")
    }

    @Test func leapDayInSeoul() throws {
        let zone = try DateText.zone("Asia/Seoul")
        let range = try DateText.dayInterval("2024-02-29", in: zone)
        #expect(DateText.timestamp(range.start, in: zone) == "2024-02-29T00:00:00+09:00")
        #expect(DateText.day(range.end, in: zone) == "2024-03-01")
    }

    @Test(arguments: [
        "", "2024-2-29", "2024-02-29 ", "2024-02-29T00:00", "2024/02/29",
        "0000-01-01", "2023-02-29", "2024-13-01", "2024-01-00", "2011-12-30",
    ])
    func invalidAndSkippedDays(_ value: String) throws {
        let zone = try DateText.zone("Pacific/Apia")
        #expect(throws: CLIError.self) { try DateText.dayInterval(value, in: zone) }
    }

    @Test func daylightSavingChanges() throws {
        let zone = try DateText.zone("America/Los_Angeles")
        let spring = try DateText.dayInterval("2025-03-09", in: zone)
        let fall = try DateText.dayInterval("2025-11-02", in: zone)
        #expect(spring.duration == 23 * 3600)
        #expect(fall.duration == 25 * 3600)
        #expect(DateText.timestamp(fall.start, in: zone) == "2025-11-02T00:00:00-07:00")
        #expect(DateText.timestamp(fall.end, in: zone) == "2025-11-03T00:00:00-08:00")
    }

    @Test func allDayBoundaryAtMidnightTransition() throws {
        let santiago = try DateText.zone("America/Santiago")
        let utc = try DateText.zone("UTC")
        let boundary = try DateText.dayInterval("2025-09-07", in: santiago).start
        let allDay = EventKitReader.wallTime(boundary, allDay: true, from: santiago, in: utc)
        let timed = EventKitReader.wallTime(boundary, allDay: false, from: santiago, in: utc)
        #expect(DateText.timestamp(allDay, in: utc) == "2025-09-07T00:00:00Z")
        #expect(DateText.timestamp(timed, in: utc) == "2025-09-07T01:00:00Z")
    }

    @Test func reminderDueDatesPreserveTheirLocalOrFixedMeaning() throws {
        let seoul = try DateText.zone("Asia/Seoul")
        let utc = try DateText.zone("UTC")
        var due = DateComponents(timeZone: utc, year: 2026, month: 12, day: 14)
        let allDay = try #require(EventKitReader.dueDate(due, in: seoul))
        #expect(DateText.timestamp(allDay, in: seoul) == "2026-12-14T00:00:00+09:00")

        due.hour = 21
        let fixed = try #require(EventKitReader.dueDate(due, in: seoul))
        #expect(DateText.timestamp(fixed, in: seoul) == "2026-12-15T06:00:00+09:00")

        due.timeZone = nil
        let floating = try #require(EventKitReader.dueDate(due, in: seoul))
        #expect(DateText.timestamp(floating, in: seoul) == "2026-12-14T21:00:00+09:00")
        #expect(EventKitReader.dueDate(DateComponents(), in: seoul) == nil)
    }
}
