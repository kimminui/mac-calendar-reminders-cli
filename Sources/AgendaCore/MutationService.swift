import Foundation

public struct MutationResult: Codable, Sendable {
    public let action: Action
    public let kind: Resource
    public let id: String?
    public let dryRun: Bool
    public let replayed: Bool
    public let verified: Bool
    public let warnings: [String]
    public let record: AgendaRecord?
    public let scope: String?

    init(_ change: Mutation, record: AgendaRecord?, replayed: Bool = false) {
        self.action = change.action
        self.kind = change.kind
        self.id = change.dryRun ? change.id : record?.id ?? change.id
        self.dryRun = change.dryRun
        self.replayed = replayed
        self.verified = !change.dryRun
        self.record = record
        self.scope = change.scope
        var warnings = [String]()
        if let risk = change.cascadeWarning { warnings.append(risk) }
        if change.scope == "future" { warnings.append("Includes this occurrence and later occurrences.") }
        if change.kind == .reminder, [.complete, .reopen, .move, .delete].contains(change.action) {
            warnings.append("Subtasks or later repeats may also be affected.")
        }
        self.warnings = warnings
    }
}

@MainActor
public enum MutationService {
    public static func perform(
        _ change: Mutation, using store: any AgendaWriter, journal: WriteJournal = WriteJournal()
    ) async throws -> MutationResult {
        var request = change
        try request.validateInput()
        try checkAccess(request, store)
        try Task.checkCancellation()
        if request.dryRun {
            // No lock file, receipt or EventKit writes for a preview.
            let current = try prepare(&request, using: store)
            return MutationResult(request, record: request.preview(current))
        }
        return try await journal.withLock {
            try checkAccess(request, store)
            // Hash only the original, validated create fields, before resolving mutable defaults.
            let body: Data
            if let key = request.idempotencyKey {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                body = try encoder.encode([request.kind.rawValue: request.values])
                if let id = try journal.lookup(key: key, request: body) {
                    // A full sync can invalidate local IDs. Never substitute a title match.
                    guard let saved = try? store.get(request.kind, id: id, occurrence: nil),
                          saved.id == id, request.matches(saved) else { throw uncertain }
                    return MutationResult(request, record: saved, replayed: true)
                }
            } else {
                body = Data()
            }

            let current = try prepare(&request, using: store)
            if let current, (request.action == .complete && current.completed == true)
                || (request.action == .reopen && current.completed == false) {
                return MutationResult(request, record: current)
            }
            try checkAccess(request, store)
            try Task.checkCancellation()
            if let key = request.idempotencyKey { try journal.begin(key: key, request: body) }
            // From here onward a failure must leave a pending receipt. Do not retry automatically.
            let saved = try store.apply(request, current: current)
            guard store.status(request.kind.service) == .fullAccess else { throw uncertain }
            if request.action == .delete {
                guard saved == nil else { throw uncertain }
            } else {
                guard let saved, request.matches(saved) else { throw uncertain }
                if let key = request.idempotencyKey {
                    try journal.finish(key: key, request: body, id: saved.id)
                }
            }
            return MutationResult(request, record: saved)
        }
    }

    private static func checkAccess(_ request: Mutation, _ store: any AgendaWriter) throws {
        guard store.status(request.kind.service) == .fullAccess else {
            throw CLIError(code: "PERMISSION_REQUIRED", message: "Full access to \(request.kind.service.rawValue) is required.")
        }
    }

    private static var uncertain: CLIError {
        CLIError(code: "OUTCOME_UNKNOWN", message: "Cannot verify the saved result. Reconcile manually before retrying.")
    }

    private static func prepare(_ request: inout Mutation, using store: any AgendaWriter) throws -> AgendaRecord? {
        if request.action == .create {
            if request.kind.isContainer {
                request.values["sourceID"] = try store.sourceID(
                    for: request.kind.service, preferredID: request.values["sourceID"]
                )
            } else {
                if request.values["containerID"] == nil {
                    let defaults = try store.containers(request.kind.service).filter(\.isDefault)
                    guard defaults.count == 1 else {
                        throw CLIError(code: "NOT_FOUND", message: "Select a destination by ID. No unique default was found.")
                    }
                    request.values["containerID"] = defaults[0].id
                }
                try checkDestination(request, store)
            }
            return nil
        }
        guard let id = request.id else { throw CLIError(code: "INVALID_ARGUMENT", message: "An ID is required.") }
        let current = try store.get(request.kind, id: id, occurrence: request.occurrence)
        guard current.kind == request.kind, current.id == id,
              request.revision == nil || request.revision == current.revision else {
            throw CLIError(code: "CONFLICT", message: "The target changed. Fetch it again before editing.")
        }
        guard current.writable, !current.kind.isContainer || current.immutable != true else {
            throw CLIError(code: "READ_ONLY", message: "The target is read-only.")
        }
        guard !(request.touches("alarms") && current.alarms?.contains("custom") == true),
              !(request.touches("recurrence") && current.recurrence == "custom") else {
            throw CLIError(code: "UNSUPPORTED_FEATURE", message: "This change could overwrite a custom alarm or repeat rule.")
        }
        if request.kind == .event {
            if current.recurring == true || current.recurrence != nil {
                guard let scope = request.scope, let occurrence = request.occurrence else {
                    throw CLIError(code: "SCOPE_REQUIRED", message: "Provide an occurrence and choose this or future.")
                }
                guard let target = current.occurrence, try Temporal.instant(target) == Temporal.instant(occurrence) else {
                    throw CLIError(code: "CONFLICT", message: "The occurrence changed or cannot be confirmed.")
                }
                if scope == "this" && request.touches("recurrence") {
                    throw CLIError(code: "INVALID_ARGUMENT", message: "Changing the recurrence rule requires future scope.")
                }
            } else if request.scope != nil || request.occurrence != nil {
                throw CLIError(code: "INVALID_ARGUMENT", message: "Only a repeating event takes an occurrence and scope.")
            }
        }
        if request.action == .move { try checkDestination(request, store) }
        if request.action == .update { try request.validateSchedule(against: current) }
        return current
    }

    private static func checkDestination(_ request: Mutation, _ store: any AgendaWriter) throws {
        guard let id = request.values["containerID"] else {
            throw CLIError(code: "INVALID_ARGUMENT", message: "Choose a destination container ID.")
        }
        let parent = try store.get(request.kind.container, id: id, occurrence: nil)
        guard parent.kind == request.kind.container, parent.id == id else {
            throw CLIError(code: "NOT_FOUND", message: "Cannot resolve the destination.")
        }
        // A calendar can forbid renaming while still allowing new events.
        guard parent.writable else { throw CLIError(code: "READ_ONLY", message: "The destination is read-only.") }
    }
}
