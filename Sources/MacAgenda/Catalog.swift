import AgendaCore
import Foundation

/// Shared by help, machine discovery, CLI validation and the JSON decoder.
struct OptionSpec: Encodable, Sendable {
    let name: String
    let type: String
    let required: Bool
    let allowed: [String]?
    let description: String
    let repeatable: Bool
    let nullable: Bool

    init(_ name: String, _ description: String, type: String = "string",
         required: Bool = false, allowed: [String]? = nil, many: Bool = false, clear: Bool = false) {
        self.name = name
        self.description = description
        self.type = type
        self.required = required
        self.allowed = allowed
        self.repeatable = many
        self.nullable = clear
    }
}

struct CommandSpec: Encodable, Sendable {
    let command: String
    let description: String
    let arguments: [OptionSpec]
    let options: [OptionSpec]
    let returns: String
    let fields: [String: String]
    let conditions: [String]

    init(_ path: String, _ help: String, _ parameters: [OptionSpec], _ shape: String,
         _ fields: [String: String], arguments: [OptionSpec] = [], conditions: [String] = []) {
        command = path
        description = help
        self.arguments = arguments
        returns = shape
        self.fields = fields
        self.conditions = conditions
        var options = parameters
        if !fields.isEmpty {
            options.append(.init("fields", "Comma-separated output fields from the schema."))
        }
        self.options = options + [
            .init("input", "JSON object or - for stdin. Use option names without leading dashes."),
            .init("json", "Emit a compact v1 JSON response.", type: "flag"),
        ]
    }
}

enum Catalog {
    static let version = "1.0.0"
    static let services = Service.allCases.map(\.rawValue)
    static let access = ["events": "AccessState", "reminders": "AccessState"]
    static let page: [OptionSpec] = [
        .init("limit", "Page size, 1 through 1000. New list and search commands default to 100.", type: "integer"),
        .init("offset", "Zero-based offset. Use page.nextOffset for the next page.", type: "integer"),
    ]
    static let zone = OptionSpec("tz", "Time zone identifier, e.g. Asia/Seoul.")
    static let date = OptionSpec("date", "One Gregorian day, YYYY-MM-DD.", type: "date")
    static let scope = OptionSpec("scope", "Required for a repeating event.", allowed: ["this", "future"])
    static let occurrence = OptionSpec("occurrence", "Original occurrence instant from event list.", type: "instant")
    static let id = OptionSpec("id", "Exact local identifier.", required: true)
    static let dry = OptionSpec("dry-run", "Validate and preview without saving.", type: "flag")
    static let agendaFields = [
        "id": "string", "kind": "events|reminders", "title": "string", "containerID": "string",
        "start": "date|instant", "end": "date|instant?", "allDay": "boolean",
        "completed": "boolean?", "occurrence": "instant?",
    ]
    static let legacyFields = [
        "id": "string", "title": "string", "source": "string", "writable": "boolean", "isDefault": "boolean",
    ]
    static let mutationFields = [
        "action": "string", "kind": "string", "id": "string?", "dryRun": "boolean", "scope": "string?",
        "replayed": "boolean", "verified": "boolean", "record": "AgendaRecord?", "warnings": "string[]",
    ]

    static func recordFields(_ resource: Resource) -> [String: String] {
        var fields = ["kind": "string", "id": "string", "title": "string", "revision": "string", "writable": "boolean"]
        let extra: [String: String]
        if resource.isContainer {
            extra = ["sourceID": "string?", "source": "string?", "isDefault": "boolean?", "immutable": "boolean?", "color": "string?"]
        } else {
            fields.merge([
                "containerID": "string", "start": "date|instant|local?", "notes": "string?", "url": "string?",
                "timeZone": "string?", "alarms": "string[]?", "recurrence": "string?", "recurring": "boolean?",
            ]) { _, value in value }
            if resource == .event {
                extra = ["end": "date|instant", "allDay": "boolean", "location": "string?",
                         "occurrence": "instant?", "availability": "string?"]
            } else {
                extra = ["due": "date|instant|local?", "priority": "integer", "completed": "boolean",
                         "completionDate": "instant?", "allDay": "boolean?"]
            }
        }
        return fields.merging(extra) { _, value in value }
    }

    static func destination(_ kind: Resource, required: Bool = false, many: Bool = false) -> OptionSpec {
        .init(kind == .event ? "calendar-id" : "list-id", "Calendar or reminder list ID.", required: required, many: many)
    }

    static let commands: [CommandSpec] = {
        let service = OptionSpec("service", "Service to authorize.", required: true, allowed: services)
        var result: [CommandSpec] = [
            .init("doctor", "Check the local environment without prompting.", [], "object",
                  access.merging(["version": "string", "os": "string", "timeZone": "string"]) { a, _ in a }),
            .init("auth status", "Inspect both permissions without prompting.", [], "object", access),
            .init("auth request", "Explicitly request full access to one service.", [dry], "object",
                  access, arguments: [service]),
            .init("schema", "Discover commands, response fields and validation rules.",
                  [.init("command", "A complete command path, e.g. 'event create'.")], "CommandCatalog",
                  ["version": "string", "commands": "CommandSpec[]", "resources": "object",
                   "accessStates": "string[]", "response": "object", "exitCodes": "object", "input": "string"]),
            .init("capabilities", "Report supported features and limits.", [], "CapabilityMatrix",
                  ["supported": "string[]", "conditional": "string[]", "unsupported": "string[]"]),
            .init("calendars", "List event calendars (legacy output).", page, "array", legacyFields),
            .init("lists", "List reminder lists (legacy output).", page, "array", legacyFields),
            .init("agenda", "Read events and due reminders for one local day.",
                  [date, zone, .init("only", "Select one service.", allowed: services),
                   destination(.event, many: true), destination(.reminder, many: true),
                   .init("include-completed", "Also show completed reminders.", type: "flag")] + page,
                  "{date,timeZone,sources,items[]}", agendaFields,
                  conditions: ["Filters cannot target an excluded service. Fields and pagination apply to items."]),
        ]
        for kind in Resource.allCases {
            let name = kind.rawValue
            let fields = recordFields(kind)
            let repeatOptions = kind == .event ? [occurrence] : []
            result.append(.init("\(name) get", "Read one \(name) by ID.", [id] + repeatOptions, "object", fields))
            var reads = ["list"]
            if !kind.isContainer { reads.append("search") }
            if kind == .event { reads.append("conflicts") }
            for verb in reads {
                let conflicts = verb == "conflicts"
                var options = page + [OptionSpec("query", "Case-insensitive keyword.", required: verb == "search")]
                var rules: [String] = []
                if !kind.isContainer {
                    options += [
                        zone, destination(kind, many: true),
                        .init("from", "Inclusive start date or timestamp.", type: "date|timestamp", required: conflicts),
                        .init("to", "Exclusive end date or timestamp.", type: "date|timestamp", required: conflicts),
                    ]
                    if conflicts { options.append(.init("exclude-id", "Exclude events with this ID.")) }
                    else { options.append(date) }
                    if conflicts {
                        rules.append("Supply both --from and --to. The end is exclusive.")
                    } else {
                        rules.append("Use --date or both --from and --to to select a period.")
                        rules.append(kind == .event ? "Default period is today." : "Default includes undated reminders and all dates.")
                    }
                }
                if kind == .reminder {
                    options.append(.init("status", "Filter by completion or due date. Default all.",
                                         allowed: ReminderStatus.allCases.map(\.rawValue)))
                    rules.append("Undated cannot be combined with a date range.")
                }
                let help = conflicts ? "Find overlapping busy events." : "Read \(name) records in deterministic order."
                result.append(.init("\(name) \(verb)", help, options, "array", fields, conditions: rules))
            }
            var actions: [Action] = [.create, .update, .delete]
            if !kind.isContainer { actions.append(.move) }
            if kind == .reminder { actions += [.complete, .reopen] }
            result += actions.map { write(kind, $0) }
        }
        return result
    }()

    private static func write(_ kind: Resource, _ action: Action) -> CommandSpec {
        let creating = action == .create
        var rules = ["Field selection preserves dryRun, verified, replayed, warnings and scope when present."]
        var opts: [OptionSpec] = [dry]
        if creating {
            opts.append(.init("idempotency-key", "Durable local operation key for retries."))
        } else {
            opts += [id, .init("revision", "Reject if the current revision differs.")]
            if kind == .event {
                opts += [occurrence, scope]
                rules.append("Repeating changes require the original occurrence and an explicit this or future scope.")
            }
        }
        if action == .delete {
            opts.append(.init("confirm", "Explicit CLI-only confirmation. Container removal cascades.", type: "flag"))
            rules.append("Requires --confirm on the command line unless --dry-run is used.")
        }
        if action == .move { opts.append(destination(kind, required: true)) }
        if creating || action == .update {
            opts.append(.init("title", "Non-empty title.", required: creating))
            if kind.isContainer {
                if creating { opts.append(.init("source-id", "Account source ID. Defaults to the default container's source.")) }
                opts.append(.init("color", "RGB hexadecimal color, #RRGGBB."))
            } else {
                if creating { opts.append(destination(kind)) }
                let clear = !creating
                opts += [
                    .init("start", "Start date or timestamp.", type: "date|timestamp",
                          required: creating && kind == .event, clear: kind == .reminder && clear),
                    zone, .init("notes", "Notes as plain text.", clear: clear),
                    .init("url", "HTTP or HTTPS link without credentials.", clear: clear),
                    .init("alarm", "Nonpositive seconds from start or absolute ISO timestamp.", many: true, clear: clear),
                    .init("recurrence", "daily|weekly|monthly|yearly with optional :interval[:count].", clear: clear),
                ]
                if kind == .event {
                    opts += [
                        .init("end", "Exclusive end. Match the start's date or instant format.", type: "date|timestamp", required: creating),
                        .init("all-day", "Explicit all-day state, inferred from dates.", type: "boolean"),
                        .init("location", "Location text.", clear: clear),
                    ]
                    rules.append("Use YYYY-MM-DD for all-day or an ISO instant with seconds and offset for both endpoints.")
                } else {
                    opts += [
                        .init("due", "Due date, floating local time or instant.", type: "date|timestamp", clear: clear),
                        .init("priority", "0 for none, 1 highest, 9 lowest.", type: "integer", clear: clear),
                    ]
                }
                if clear {
                    opts.append(.init("clear", "Remove a field, equivalent to JSON null.",
                                      allowed: opts.filter(\.nullable).map(\.name), many: true))
                }
            }
        }
        let target = kind == .event ? "an event" : "a " + kind.rawValue.replacingOccurrences(of: "-", with: " ")
        return CommandSpec("\(kind.rawValue) \(action.rawValue)", "\(action.rawValue.capitalized) \(target).",
                           opts, "MutationResult", mutationFields, conditions: rules)
    }
}
