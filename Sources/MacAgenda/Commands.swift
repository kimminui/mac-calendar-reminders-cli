import AgendaCore
import AgendaEventKit
import Darwin
import Foundation

@main
enum MacAgenda {
    @MainActor static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        let asJSON = args.contains("--json")
        do {
            if args == ["--version"] { print(Catalog.version); return }
            if args.isEmpty || args.first == "help" || args.last == "--help" || args.last == "-h" {
                let path = args.first == "help" ? args.dropFirst() : args.dropLast()
                print(try Discovery.help(path.joined(separator: " ")))
                return
            }
            guard let spec = Catalog.commands.first(where: { args.starts(with: $0.command.components(separatedBy: " ")) })
            else { throw invalid("Unknown or incomplete command. See macagenda --help.") }
            let count = spec.command.components(separatedBy: " ").count
            let input = try Input(spec: spec, arguments: Array(args.dropFirst(count)))
            let task = Task { @MainActor in try await input.execute(using: EventKitReader()) }
            let interrupts = [SIGINT, SIGTERM].map { number in
                signal(number, SIG_IGN)
                let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
                source.setEventHandler { task.cancel() }
                source.resume()
                return source
            }
            // Native synchronous calls cannot be cancelled. A pending receipt survives a hard stop.
            let writing = input.isWrite && !input.flag("dry-run")
            let watchdog = DispatchSource.makeTimerSource(queue: .global())
            watchdog.schedule(deadline: .now() + 120)
            watchdog.setEventHandler {
                Output.fail(CLIError(code: writing ? "OUTCOME_UNKNOWN" : "TIMEOUT",
                                     message: "Execution deadline reached. Check the result before retrying."), asJSON: asJSON)
            }
            watchdog.resume()
            defer {
                watchdog.cancel()
                interrupts.forEach { $0.cancel() }
            }
            try await task.value
        } catch let error as CLIError {
            Output.fail(error, asJSON: asJSON)
        } catch is CancellationError {
            Output.fail(CLIError(code: "CANCELLED", message: "Request cancelled."), asJSON: asJSON)
        } catch {
            Output.fail(CLIError(code: "INTERNAL_ERROR", message: "Could not complete the operation."), asJSON: asJSON)
        }
    }
}

extension Input {
    var isWrite: Bool {
        guard let verb = spec.command.split(separator: " ").last else { return false }
        return Action(rawValue: String(verb)) != nil
    }

    @MainActor
    func execute(using store: any AgendaWriter, journal: WriteJournal = WriteJournal(),
                 jsonSink: ((Data) -> Void)? = nil) async throws {
        let output = Output(input: self, jsonSink: jsonSink)
        switch spec.command {
        case "doctor", "auth status":
            var states = Dictionary(uniqueKeysWithValues: Service.allCases.map {
                ($0.rawValue, store.status($0).rawValue)
            })
            if spec.command == "doctor" {
                states["version"] = Catalog.version
                states["os"] = ProcessInfo.processInfo.operatingSystemVersionString
                states["timeZone"] = TimeZone.current.identifier
            }
            try output.single(states)
        case "auth request":
            guard let name = self["service"], let service = Service(rawValue: name) else {
                throw invalid("Choose events or reminders.")
            }
            let state = flag("dry-run") ? store.status(service) : try await store.request(service)
            guard flag("dry-run") || state == .fullAccess else {
                throw CLIError(code: "PERMISSION_REQUIRED",
                               message: "\(name) access: \(state.rawValue). Check System Settings > Privacy & Security.")
            }
            try output.single([name: state.rawValue])
        case "schema": try output.schema(Discovery.schema(self["command"]))
        case "capabilities": try output.single(Discovery.capabilities)
        case "calendars", "lists":
            let rows = try store.containers(spec.command == "calendars" ? .events : .reminders)
            try output.collection(rows.sorted { ($0.source, $0.title, $0.id) < ($1.source, $1.title, $1.id) })
        case "agenda":
            let day = try await DailyAgenda.read(
                from: store, date: self["date"], zone: self["tz"], only: self["only"].flatMap(Service.init),
                calendarIDs: many("calendar-id"), listIDs: many("list-id"), includeCompleted: flag("include-completed")
            )
            try output.collection(day.items, day: day)
        default:
            let path = spec.command.components(separatedBy: " ")
            guard path.count == 2, let kind = Resource(rawValue: path[0]) else { throw invalid("Unknown resource.") }
            if let action = Action(rawValue: path[1]) {
                let change = mutation(kind, action)
                let result = try await MutationService.perform(change, using: store, journal: journal)
                try output.single(result)
            } else if path[1] == "get", let id = self["id"] {
                try output.single(store.get(kind, id: id, occurrence: self["occurrence"]))
            } else {
                var query = RecordQuery()
                query.date = self["date"]
                query.from = self["from"]
                query.to = self["to"]
                query.zone = self["tz"]
                query.containerIDs = many(kind == .event ? "calendar-id" : "list-id")
                query.keyword = self["query"]
                query.conflicts = path[1] == "conflicts"
                query.excludeID = self["exclude-id"]
                query.status = self["status"].flatMap(ReminderStatus.init) ?? .all
                try output.collection(await query.read(kind, using: store))
            }
        }
    }

    func mutation(_ kind: Resource, _ action: Action) -> Mutation {
        let mapped = ["calendar-id": "containerID", "list-id": "containerID", "source-id": "sourceID",
                      "all-day": "allDay", "tz": "timeZone", "alarm": "alarms"]
        var values = [String: String]()
        for name in ["title", "color", "start", "end", "due", "notes", "url", "priority", "location", "recurrence"]
            + Array(mapped.keys) {
            if let supplied = entries[name] {
                values[mapped[name] ?? name] = supplied.joined(separator: ",")
            }
        }
        return Mutation(
            kind: kind, action: action, id: self["id"], occurrence: self["occurrence"], scope: self["scope"],
            revision: self["revision"], values: values, clear: Set(cleared.map { mapped[$0] ?? $0 }),
            dryRun: flag("dry-run"), confirm: flag("confirm"), idempotencyKey: self["idempotency-key"]
        )
    }
}
