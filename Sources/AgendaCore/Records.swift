import Foundation

public enum Resource: String, Codable, CaseIterable, Sendable {
    case calendar, event, reminderList = "reminder-list", reminder

    public var service: Service {
        self == .calendar || self == .event ? .events : .reminders
    }
    public var isContainer: Bool { self == .calendar || self == .reminderList }
    public var container: Resource { service == .events ? .calendar : .reminderList }
}

/// A calendar, reminder list or item, with inapplicable fields omitted in JSON.
public struct AgendaRecord: Codable, Sendable, Equatable {
    public var kind: Resource
    public var id: String
    public var title: String
    public var writable: Bool
    public var revision: String
    public var sourceID: String?
    public var source: String?
    public var isDefault: Bool?
    public var immutable: Bool?
    public var color: String?
    public var containerID: String?
    public var start: String?
    public var end: String?
    public var allDay: Bool?
    public var timeZone: String?
    public var location: String?
    public var notes: String?
    public var url: String?
    public var alarms: [String]?
    public var recurrence: String?
    public var recurring: Bool?
    public var occurrence: String?
    public var due: String?
    public var priority: Int?
    public var completed: Bool?
    public var completionDate: String?
    public var availability: String?

    public init(kind: Resource, id: String, title: String, writable: Bool, revision: String) {
        self.kind = kind
        self.id = id
        self.title = title
        self.writable = writable
        self.revision = revision
    }
}

public enum Action: String, Codable, Sendable {
    case create, update, move, delete, complete, reopen
}

public struct Mutation: Codable, Sendable {
    public let kind: Resource
    public let action: Action
    public var id: String?
    public var occurrence: String?
    public var scope: String?
    public var revision: String?
    public var values: [String: String]
    public var clear: Set<String>
    public var dryRun: Bool
    public var confirm: Bool
    public var idempotencyKey: String?

    public init(kind: Resource, action: Action, id: String? = nil, occurrence: String? = nil,
                scope: String? = nil, revision: String? = nil, values: [String: String] = [:],
                clear: Set<String> = [], dryRun: Bool = false, confirm: Bool = false,
                idempotencyKey: String? = nil) {
        self.kind = kind
        self.action = action
        self.id = id
        self.occurrence = occurrence
        self.scope = scope
        self.revision = revision
        self.values = values
        self.clear = clear
        self.dryRun = dryRun
        self.confirm = confirm
        self.idempotencyKey = idempotencyKey
    }
}

@MainActor
public protocol RecordReader: AgendaReader {
    func records(_ kind: Resource, interval: DateInterval?, timeZone: TimeZone,
                 containerIDs: [String]?, completed: Bool?) async throws -> [AgendaRecord]
    func get(_ kind: Resource, id: String, occurrence: String?) throws -> AgendaRecord
}

@MainActor
public protocol AgendaWriter: RecordReader {
    func sourceID(for service: Service, preferredID: String?) throws -> String
    /// Recheck the revision, apply only the supplied fields, and read back the saved object.
    /// A verified deletion returns nil.
    func apply(_ change: Mutation, current: AgendaRecord?) throws -> AgendaRecord?
}
