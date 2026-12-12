import Foundation
import Testing
import AgendaCore
@testable import AgendaEventKit

struct ConversionTests {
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
