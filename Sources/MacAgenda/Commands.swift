import AgendaEventKit
import AgendaCore
import ArgumentParser
import Foundation

private let version = "0.1.0-dev"

/// All subcommands share a single main-actor reader and the same output protocol.
private protocol Operation: ParsableCommand {
    @MainActor func execute(using reader: any AgendaReader) async throws
}

private struct Root: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "macagenda",
        abstract: "Read Apple Calendar and Reminders on your Mac.",
        version: version,
        subcommands: [Doctor.self, Auth.self, Calendars.self, Lists.self, Agenda.self]
    )
}

private struct Doctor: Operation {
    static let configuration = CommandConfiguration(abstract: "Show local diagnostics without requesting access.")
    @OptionGroup var output: Output

    @MainActor func execute(using reader: any AgendaReader) async throws {
        let details = [
            "version": version,
            "os": ProcessInfo.processInfo.operatingSystemVersionString,
            "timeZone": TimeZone.current.identifier,
            "events": reader.status(.events).rawValue,
            "reminders": reader.status(.reminders).rawValue,
        ]
        try output.show(details) { details.keys.sorted().map { "\($0)\t\(details[$0] ?? "")" } }
    }
}

private struct Auth: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Check access or explicitly request permission for one service.",
        subcommands: [Status.self, Request.self]
    )

    struct Status: Operation {
        static let configuration = CommandConfiguration(abstract: "Show both access states without prompting.")
        @OptionGroup var output: Output

        @MainActor func execute(using reader: any AgendaReader) async throws {
            let states = Dictionary(uniqueKeysWithValues: Service.allCases.map {
                ($0.rawValue, reader.status($0).rawValue)
            })
            try output.show(states) { states.keys.sorted().map { "\($0)\t\(states[$0] ?? "")" } }
        }
    }

    struct Request: Operation {
        static let configuration = CommandConfiguration(abstract: "Ask macOS for full access to events or reminders.")
        @Argument(help: "Choose events or reminders.") var service: String
        @OptionGroup var output: Output

        @MainActor func execute(using reader: any AgendaReader) async throws {
            let selected = try parseService(service)
            let state = try await reader.request(selected)
            guard state == .fullAccess else {
                throw CLIError(
                    code: "PERMISSION_REQUIRED",
                    message: "\(service) access: \(state.rawValue). Check System Settings > Privacy & Security."
                )
            }
            try output.show([service: state.rawValue]) { ["\(service)\t\(state.rawValue)"] }
        }
    }
}

private func parseService(_ value: String) throws -> Service {
    guard let result = Service(rawValue: value) else {
        throw CLIError(code: "INVALID_ARGUMENT", message: "Choose events or reminders.")
    }
    return result
}

private struct Calendars: Operation {
    static let configuration = CommandConfiguration(abstract: "List event calendars with IDs and account names.")
    @OptionGroup var output: Output

    @MainActor func execute(using reader: any AgendaReader) async throws {
        try output.containers(reader.containers(.events))
    }
}

private struct Lists: Operation {
    static let configuration = CommandConfiguration(abstract: "List reminder lists with IDs and account names.")
    @OptionGroup var output: Output

    @MainActor func execute(using reader: any AgendaReader) async throws {
        try output.containers(reader.containers(.reminders))
    }
}

private struct Agenda: Operation {
    static let configuration = CommandConfiguration(
        abstract: "Show overlapping events and reminders due on one calendar day."
    )
    @Option(help: "Gregorian YYYY-MM-DD. Defaults to today in the selected zone.") var date: String?
    @Option(help: "Time zone such as Asia/Seoul. Defaults to the Mac's current zone.") var tz: String?
    @Option(help: "Limit access to events or reminders. Default requires both.") var only: String?
    @Option(name: .customLong("calendar-id"), help: "Limit events to this calendar ID. Repeatable.")
    var calendarIDs: [String] = []
    @Option(name: .customLong("list-id"), help: "Limit reminders to this list ID. Repeatable.")
    var listIDs: [String] = []
    @Flag(help: "Include completed reminders due that day.") var includeCompleted = false
    @OptionGroup var output: Output

    @MainActor func execute(using reader: any AgendaReader) async throws {
        let day = try await DailyAgenda.read(
            from: reader, date: date, zone: tz, only: try only.map(parseService),
            calendarIDs: calendarIDs, listIDs: listIDs, includeCompleted: includeCompleted
        )
        try output.agenda(day)
    }
}

@main
enum MacAgenda {
    @MainActor static func main() async {
        do {
            var parsed = try Root.parseAsRoot()
            if let command = parsed as? any Operation {
                try await command.execute(using: EventKitReader())
            } else {
                try parsed.run()
            }
        } catch {
            let failure: CLIError
            if let issue = error as? CLIError {
                failure = issue
            } else {
                let status = Root.exitCode(for: error)
                if status == .success { Root.exit(withError: error) }
                let usage = status == .validationFailure
                failure = CLIError(
                    code: usage ? "INVALID_ARGUMENT" : "INTERNAL_ERROR",
                    message: usage ? Root.message(for: error) : "Could not complete the operation."
                )
            }
            Output.fail(failure, asJSON: CommandLine.arguments.contains("--json"))
        }
    }
}
