import Foundation

public enum ReminderStatus: String, CaseIterable, Sendable {
    case all, incomplete, completed, overdue, undated
}

public struct RecordQuery: Sendable {
    public var date: String?
    public var from: String?
    public var to: String?
    public var zone: String?
    public var keyword: String?
    public var containerIDs: [String] = []
    public var status: ReminderStatus = .all
    public var conflicts = false
    public var excludeID: String?

    public init() {}

    public func interval(for kind: Resource, in tz: TimeZone, now: Date) throws -> DateInterval? {
        if kind.isContainer { return nil }
        if let from, let to, date == nil {
            let lower = try Temporal.date(from, in: tz)
            let upper = try Temporal.date(to, in: tz)
            guard upper > lower else { throw invalid("The exclusive end must be after the start.") }
            return DateInterval(start: lower, end: upper)
        }
        guard from == nil, to == nil, !conflicts else {
            throw invalid("Use --from and --to together, without --date.")
        }
        if kind == .reminder && date == nil { return nil }
        return try DateText.dayInterval(date, in: tz, now: now)
    }

    @MainActor
    public func read(
        _ kind: Resource, using store: any RecordReader, now: Date = Date()
    ) async throws -> [AgendaRecord] {
        let tz = try DateText.zone(zone)
        let bounds = try interval(for: kind, in: tz, now: now)
        if status == .undated && bounds != nil {
            throw invalid("An undated filter cannot include a due date range.")
        }
        if let keyword, keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw invalid("Supply a non-empty search term.")
        }
        let completed: Bool? = switch status {
        case .completed: true
        case .incomplete, .overdue: false
        default: nil
        }
        guard store.status(kind.service) == .fullAccess else {
            throw CLIError(code: "PERMISSION_REQUIRED", message: "Full access to \(kind.service.rawValue) is required.")
        }
        let rows = try await store.records(
            kind, interval: bounds, timeZone: tz, containerIDs: containerIDs.isEmpty ? nil : containerIDs,
            completed: completed
        )
        let today = try DateText.dayInterval(nil, in: tz, now: now)
        let locale = Locale(identifier: "en_US_POSIX")
        var keyed = [(AgendaRecord, Date)]()
        for (index, row) in rows.enumerated() {
            if index.isMultiple(of: 128) { try Task.checkCancellation() }
            guard row.id != excludeID else { continue }
            if let keyword, ![row.title, row.notes, row.location, row.url].contains(where: {
                $0?.range(of: keyword, options: [.caseInsensitive, .diacriticInsensitive], locale: locale) != nil
            }) { continue }
            if conflicts, row.availability == "free" { continue }
            var key = Date.distantFuture
            if kind == .reminder {
                if let completed, completed != row.completed { continue }
                if status == .undated && row.due != nil { continue }
                if let due = row.due {
                    key = try Temporal.storedDate(due, in: tz)
                    if let bounds, key < bounds.start || key >= bounds.end { continue }
                    if status == .overdue && key >= (Temporal.isDay(due) ? today.start : now) { continue }
                } else if status == .overdue || bounds != nil { continue }
            } else if kind == .event, let start = row.start {
                key = try Temporal.storedDate(start, in: tz)
                if let bounds, let end = row.end {
                    let finish = try Temporal.storedDate(end, in: tz)
                    guard key < bounds.end, finish > bounds.start || (key == finish && key == bounds.start) else { continue }
                    if conflicts && key == finish { continue }
                }
            }
            keyed.append((row, key))
        }
        return keyed.sorted {
            if $0.1 != $1.1 { return $0.1 < $1.1 }
            let a = $0.0, b = $1.0
            return (a.title, a.id, a.occurrence ?? "") < (b.title, b.id, b.occurrence ?? "")
        }.map(\.0)
    }

    private func invalid(_ text: String) -> CLIError {
        CLIError(code: "INVALID_ARGUMENT", message: text)
    }
}
