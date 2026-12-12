import Darwin
import AgendaCore
import ArgumentParser
import Foundation

struct Output: ParsableArguments {
    @Flag(help: "Emit a single JSON object on stdout, including on failure.") var json = false

    private struct Success<Value: Encodable>: Encodable {
        let schemaVersion = 1
        let ok = true
        let data: Value
    }

    private struct Failure: Encodable {
        let schemaVersion = 1
        let ok = false
        let error: CLIError
    }

    private static func writeJSON(_ value: some Encodable) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        print(String(decoding: try encoder.encode(value), as: UTF8.self))
    }

    func show(_ value: some Encodable, lines: () -> [String]) throws {
        if json {
            try Self.writeJSON(Success(data: value))
        } else {
            for line in lines() { print(line) }
        }
    }

    // Calendar and list content can contain control sequences, newlines and tabs.
    private func field(_ text: String) -> String {
        text.components(separatedBy: .controlCharacters.union(.newlines)).joined(separator: " ")
    }

    func containers(_ containers: [ContainerInfo]) throws {
        let sorted = containers.sorted { ($0.source, $0.title, $0.id) < ($1.source, $1.title, $1.id) }
        try show(sorted) {
            ["ACCOUNT\tNAME\tID\tWRITABLE\tDEFAULT"] + sorted.map {
                [field($0.source), field($0.title), field($0.id), String($0.writable), String($0.isDefault)]
                    .joined(separator: "\t")
            }
        }
    }

    func agenda(_ day: DailyAgenda) throws {
        try show(day) {
            var lines = ["\(day.date)  \(day.timeZone)  \(day.sources.map(\.rawValue).joined(separator: ", "))"]
            if day.items.isEmpty { lines.append("No matching items.") }
            for item in day.items {
                let type = item.kind == .events ? "event" : (item.completed == true ? "[x]" : "[ ]")
                let when = item.start + (item.end.map { " → \($0)" } ?? "")
                lines.append("\(type)\t\(when)\t\(field(item.title))")
            }
            return lines
        }
    }

    static func fail(_ error: CLIError, asJSON: Bool) -> Never {
        if asJSON {
            try? writeJSON(Failure(error: error))
        } else {
            FileHandle.standardError.write(Data("Error [\(error.code)] \(error.message)\n".utf8))
        }
        Darwin.exit(error.code == "INVALID_ARGUMENT" ? 2 : 1)
    }
}
