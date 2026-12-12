import AgendaCore
import Foundation

enum Discovery {
    static func schema(_ name: String?) throws -> [String: Any] {
        let selected = Catalog.commands.filter { name == nil || name == $0.command }
        guard !selected.isEmpty else { throw invalid("Unknown command path.") }
        let resources = Dictionary(uniqueKeysWithValues: Resource.allCases.map { ($0.rawValue, Catalog.recordFields($0)) })
        return [
            "version": Catalog.version,
            "commands": try Output.object(selected),
            "resources": resources,
            "accessStates": ["notDetermined", "restricted", "denied", "writeOnly", "fullAccess", "unknown"],
            "response": [
                "success": ["schemaVersion": 1, "ok": true, "data": "command output", "page": "optional pagination"],
                "failure": ["schemaVersion": 1, "ok": false, "error": ["code": "string", "message": "string"]],
                "page": ["offset": "integer", "count": "integer", "total": "integer", "nextOffset": "integer?"],
            ] as [String: Any],
            "exitCodes": ["0": "success", "1": "runtime error", "2": "invalid input"],
            "input": "Use flag names without -- as JSON keys. Send null to clear nullable fields. Repeatable options accept arrays. Keep json, input and confirm on the CLI.",
        ]
    }

    static let capabilities = [
        "supported": [
            "calendar", "reminder-list", "event", "reminder", "search", "conflicts", "moves",
            "reminder-completion", "daily-agenda", "time-alarms", "simple-recurrence", "dry-run",
            "idempotent-create", "revision-check", "pagination", "json-stdin",
        ],
        "conditional": [
            "calendar-and-list-writes-depend-on-source", "this-and-future-event-scopes",
            "provider-alarm-and-recurrence-limits", "full-access-required",
        ],
        "unsupported": [
            "subtasks", "tags", "sections", "smart-list-definitions", "attachments", "flagged",
            "invitations", "sharing", "assignment", "account-management", "complex-recurrence-editing",
            "location-alarms", "reminder-occurrence-scope", "background-scheduler",
        ],
    ]

    static func help(_ path: String) throws -> String {
        var lines = ["OVERVIEW: Manage Apple Calendar and Reminders locally on macOS.", ""]
        if let spec = Catalog.commands.first(where: { $0.command == path }) {
            let arguments = spec.arguments.map { " <\($0.name)>" }.joined()
            lines += ["USAGE: macagenda \(path)\(arguments) [options]", "", spec.description]
            for arg in spec.arguments {
                lines.append("\(arg.name)  \(arg.description) \((arg.allowed ?? []).joined(separator: "|"))")
            }
            lines += spec.conditions
            lines += ["", "OPTIONS:"]
            for option in spec.options {
                let value = option.type == "flag" ? "" : " <\(option.type)>"
                let choices = option.allowed.map { " [\($0.joined(separator: "|"))]" } ?? ""
                let more = option.repeatable ? " (repeatable)" : ""
                let required = option.required ? " (required)" : ""
                lines.append("  --\(option.name)\(value)  \(option.description)\(choices)\(more)\(required)")
            }
        } else {
            let prefix = path.isEmpty ? "" : path + " "
            let group = Catalog.commands.filter { $0.command.hasPrefix(prefix) }
            guard !group.isEmpty else { throw invalid("Unknown command. See macagenda --help.") }
            lines += ["USAGE: macagenda \(prefix)<command> [options]", "", "COMMANDS:"]
            var seen = Set<String>()
            for entry in group {
                let suffix = entry.command.dropFirst(prefix.count)
                guard let name = suffix.split(separator: " ").first, seen.insert(String(name)).inserted else { continue }
                let description = suffix == name ? entry.description : "See macagenda \(prefix)\(name) --help."
                lines.append("  \(name)    \(description)")
            }
        }
        lines += ["  -h, --help  Show help.", "  --version  Show version."]
        return lines.joined(separator: "\n")
    }
}
