import AgendaCore
import Darwin
import Foundation

func invalid(_ reason: String) -> CLIError {
    CLIError(code: "INVALID_ARGUMENT", message: reason)
}

struct Input {
    let spec: CommandSpec
    private(set) var entries: [String: [String]] = [:]
    private(set) var cleared: Set<String> = []
    var fields: [String] = []
    var limit: Int?
    var offset = 0

    subscript(_ key: String) -> String? { entries[key]?.first }
    func many(_ name: String) -> [String] { entries[name] ?? [] }
    func flag(_ name: String) -> Bool { self[name] == "true" }

    init(spec: CommandSpec, arguments: [String]) throws {
        self.spec = spec
        let options = Dictionary(uniqueKeysWithValues: spec.options.map { ($0.name, $0) })
        var args = arguments[...]
        var positions = spec.arguments[...]
        var json: String?
        while let token = args.popFirst() {
            if !token.hasPrefix("--") {
                guard let position = positions.popFirst() else { throw invalid("Unexpected argument. See --help.") }
                try insert(token, for: position)
                continue
            }
            let pair = token.dropFirst(2).split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let raw = pair.first, let option = options[String(raw)] else {
                throw invalid("Unknown option. Check the command schema.")
            }
            if option.type == "flag" {
                guard pair.count == 1 else { throw invalid("Flag --\(option.name) takes no value.") }
                try insert("true", for: option)
                continue
            }
            let value: String
            if pair.count == 2 { value = String(pair[1]) }
            else if let next = args.popFirst(), !next.hasPrefix("--") { value = next }
            else { throw invalid("Missing value for --\(option.name).") }
            if option.name == "input" {
                guard json == nil else { throw invalid("Use --input only once.") }
                json = value
            } else {
                try insert(value, for: option)
            }
        }
        if let json { try mergeJSON(json) }
        for option in spec.arguments + spec.options where option.required && self[option.name] == nil {
            throw invalid("Missing required \(option.name).")
        }
        if let text = self["fields"] {
            fields = text.components(separatedBy: ",")
            guard fields.allSatisfy({ spec.fields[$0] != nil }), Set(fields).count == fields.count else {
                throw invalid("Choose unique output fields from the command schema.")
            }
        }
        if let text = self["limit"] {
            guard let size = Int(text), (1...1000).contains(size) else {
                throw invalid("Limit must be between 1 and 1000.")
            }
            limit = size
        } else if spec.returns == "array" && spec.command.contains(" ") { limit = 100 }
        if let text = self["offset"] {
            guard let value = Int(text), value >= 0 else { throw invalid("Offset must be nonnegative.") }
            offset = value
        }
        for name in many("clear") {
            guard self[name] == nil, cleared.insert(name).inserted else {
                throw invalid("Do not clear a field twice or combine clearing with setting.")
            }
        }
    }

    private mutating func insert(_ value: String, for spec: OptionSpec) throws {
        guard !value.utf8.contains(0), !value.isEmpty else { throw invalid("Provide a nonempty \(spec.name).") }
        guard spec.repeatable || self[spec.name] == nil else { throw invalid("Duplicate \(spec.name).") }
        if let allowed = spec.allowed, !allowed.contains(value) {
            throw invalid("Choose \(spec.name) from \(allowed.joined(separator: ", ")).")
        }
        if spec.type == "integer", Int(value) == nil { throw invalid("Expected an integer for \(spec.name).") }
        if spec.type == "boolean", !["true", "false"].contains(value) {
            throw invalid("Expected true or false for \(spec.name).")
        }
        if spec.type == "instant" { _ = try Temporal.instant(value) }
        entries[spec.name, default: []].append(value)
    }

    private mutating func mergeJSON(_ raw: String) throws {
        let data = raw == "-" ? try Self.readPipe() : Data(raw.utf8)
        guard data.count <= Self.maxBytes, String(data: data, encoding: .utf8) != nil,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw invalid("Supply a UTF-8 JSON object up to 1 MiB.")
        }
        // JSONSerialization coalesces repeated names, including escaped aliases.
        // Only flat objects and arrays of scalars belong to this input grammar.
        var quoted = false, escaped = false, names = 0
        for byte in data {
            if escaped { escaped = false }
            else if quoted && byte == 0x5C { escaped = true }
            else if byte == 0x22 { quoted.toggle() }
            else if !quoted && byte == 0x3A { names += 1 }
        }
        guard names == object.count, !data.contains(0) else {
            throw invalid("Use a flat UTF-8 JSON object with unique keys.")
        }
        let known = spec.arguments + spec.options
        for key in object.keys.sorted() {
            guard !["confirm", "input", "json"].contains(key),
                  let option = known.first(where: { $0.name == key }), let value = object[key] else {
                throw invalid("Unknown JSON field or command-line-only control.")
            }
            guard self[key] == nil else { throw invalid("Do not supply \(key) in both JSON and flags.") }
            if value is NSNull {
                guard option.nullable else { throw invalid("Cannot clear \(key).") }
                cleared.insert(key)
                continue
            }
            let values = value as? [Any]
            guard values == nil || option.repeatable, values?.isEmpty != true else {
                throw invalid("Unexpected or empty array for \(key).")
            }
            for entry in values ?? [value] {
                let encoded: String
                if let number = entry as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID(),
                   ["flag", "boolean"].contains(option.type) {
                    encoded = String(number.boolValue)
                } else if let number = entry as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                          option.type == "integer" {
                    encoded = number.stringValue
                } else if let text = entry as? String, !["integer", "boolean", "flag"].contains(option.type) {
                    encoded = text
                } else { throw invalid("Wrong JSON value type for \(key).") }
                try insert(encoded, for: option)
            }
        }
    }

    private static let maxBytes = 1_048_576

    private static func readPipe() throws -> Data {
        guard isatty(STDIN_FILENO) == 0 else { throw invalid("Pipe a JSON object into --input -.") }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        let deadline = ProcessInfo.processInfo.systemUptime + 15
        while data.count <= maxBytes {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
            guard remaining > 0, poll(&descriptor, 1, Int32(remaining * 1000)) > 0 else {
                throw CLIError(code: "TIMEOUT", message: "Timed out waiting for stdin.")
            }
            let count = read(STDIN_FILENO, &buffer, buffer.count)
            if count == 0 { return data }
            guard count > 0 else { throw invalid("Unable to read stdin.") }
            data.append(contentsOf: buffer.prefix(count))
        }
        throw invalid("JSON input exceeds 1 MiB.")
    }
}
