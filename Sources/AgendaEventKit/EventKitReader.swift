import AgendaCore
import EventKit
import Foundation

extension Service {
    var entity: EKEntityType { self == .events ? .event : .reminder }
    var container: Resource { self == .events ? .calendar : .reminderList }
}

@MainActor
public final class EventKitReader: AgendaReader {
    // Diagnostics must not initialize EventKit until a request actually needs the store.
    lazy var store = EKEventStore()

    public init() {}

    public func status(_ service: Service) -> AccessState {
        switch EKEventStore.authorizationStatus(for: service.entity) {
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        case .denied: .denied
        case .writeOnly: .writeOnly
        case .fullAccess: .fullAccess
        @unknown default: .unknown
        }
    }

    public func request(_ service: Service) async throws -> AccessState {
        let before = status(service)
        guard before == .notDetermined || before == .writeOnly else { return before }
        _ = try await TimedRequest<Bool>.run(timeout: .seconds(60)) { finish in
            let receive: @Sendable (Bool, Error?) -> Void = { granted, error in
                if error == nil {
                    finish(.success(granted))
                } else {
                    finish(.failure(CLIError(code: "AUTH_FAILED", message: "Unable to request \(service.rawValue) access.")))
                }
            }
            switch service {
            case .events: store.requestFullAccessToEvents(completion: receive)
            case .reminders: store.requestFullAccessToReminders(completion: receive)
            }
            // The system's privacy prompt has no cancellation API.
            return nil
        }
        return status(service)
    }

    func requireAccess(_ service: Service) throws {
        guard status(service) == .fullAccess else {
            throw CLIError(code: "PERMISSION_REQUIRED", message: "Full access to \(service.rawValue) is required.")
        }
        try Task.checkCancellation()
    }

    func defaultCalendar(_ service: Service) -> EKCalendar? {
        switch service {
        case .events: store.defaultCalendarForNewEvents
        case .reminders: store.defaultCalendarForNewReminders()
        }
    }

    public func containers(_ service: Service) throws -> [ContainerInfo] {
        try containerRecords(service).map {
            ContainerInfo(id: $0.id, title: $0.title, source: $0.source ?? "", writable: $0.writable,
                          isDefault: $0.isDefault == true)
        }
    }

    func containerRecords(_ service: Service) throws -> [AgendaRecord] {
        try requireAccess(service)
        let defaultID = defaultCalendar(service)?.calendarIdentifier
        let items = try store.calendars(for: service.entity).map {
            try Mapping.container($0, service: service, defaultID: defaultID)
        }
        try requireAccess(service)
        return items
    }

    func selectedCalendars(_ service: Service, ids: [String]?) throws -> [EKCalendar]? {
        try requireAccess(service)
        guard let ids else { return nil }
        let requested = Set(ids)
        let selected = store.calendars(for: service.entity).filter { requested.contains($0.calendarIdentifier) }
        guard !requested.isEmpty, Set(selected.map(\.calendarIdentifier)) == requested else {
            throw Self.notFound
        }
        return selected
    }

    static var notFound: CLIError {
        CLIError(code: "NOT_FOUND", message: "No exact match. Refresh the IDs and occurrence from a new query.")
    }
}

extension EventKitReader: RecordReader {
    public func records(
        _ kind: Resource, interval: DateInterval?, timeZone: TimeZone,
        containerIDs: [String]?, completed: Bool?
    ) async throws -> [AgendaRecord] {
        switch kind {
        case .calendar, .reminderList:
            return try containerRecords(kind.service)
        case .event:
            guard let interval else {
                throw CLIError(code: "INVALID_ARGUMENT", message: "An event query needs a date or range.")
            }
            return try eventRecords(in: interval, timeZone: timeZone, calendarIDs: containerIDs)
        case .reminder:
            return try await reminderRecords(in: interval, timeZone: timeZone, listIDs: containerIDs, completed: completed)
        }
    }

    public func get(_ kind: Resource, id: String, occurrence: String?) throws -> AgendaRecord {
        try requireAccess(kind.service)
        let record: AgendaRecord
        switch kind {
        case .calendar, .reminderList:
            guard let calendar = try selectedCalendars(kind.service, ids: [id])?.first else { throw Self.notFound }
            record = try Mapping.container(calendar, service: kind.service, defaultID: defaultCalendar(kind.service)?.calendarIdentifier)
        case .event:
            let event = try resolveEvent(id: id, occurrence: occurrence)
            guard let result = try Mapping.event(event) else { throw Self.notFound }
            record = result
        case .reminder:
            guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder,
                  let result = try Mapping.reminder(reminder) else { throw Self.notFound }
            record = result
        }
        try requireAccess(kind.service)
        return record
    }
}
