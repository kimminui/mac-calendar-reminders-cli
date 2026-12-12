import AgendaCore
import Darwin
import Foundation

/// Keep legacy data shapes intact. Pagination metadata lives beside 'data'.
struct Output {
    let input: Input
    var jsonSink: ((Data) -> Void)? = nil

    static func object(_ value: some Encodable) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
    }

    private func filter(_ value: Any) -> Any {
        guard !input.fields.isEmpty, let dictionary = value as? [String: Any] else { return value }
        let safety = input.isWrite ? ["dryRun", "verified", "replayed", "warnings", "scope"] : []
        return dictionary.filter { input.fields.contains($0.key) || safety.contains($0.key) }
    }

    func single(_ value: some Encodable) throws {
        try render(filter(Self.object(value)))
    }

    func schema(_ value: [String: Any]) throws {
        try render(filter(value))
    }

    func collection<T: Encodable>(_ rows: [T], day: DailyAgenda? = nil) throws {
        let start = min(input.offset, rows.count)
        let end = start + min(input.limit ?? rows.count, rows.count - start)
        let slice = try Self.object(Array(rows[start..<end]))
        guard let results = slice as? [Any] else { throw invalid("Expected an array result.") }
        let items = results.map(filter)
        var page: [String: Any] = [:]
        if input.limit != nil || input.offset > 0 {
            page = ["offset": input.offset, "count": items.count, "total": rows.count]
            if end < rows.count { page["nextOffset"] = end }
        }
        if let day {
            let payload: [String: Any] = [
                "date": day.date, "timeZone": day.timeZone,
                "sources": day.sources.map(\.rawValue), "items": items,
            ]
            try render(payload, page: page)
        } else {
            try render(items, page: page)
        }
    }

    func render(_ value: Any, page: [String: Any] = [:]) throws {
        if input.flag("json") {
            var payload: [String: Any] = ["schemaVersion": 1, "ok": true, "data": value]
            if !page.isEmpty { payload["page"] = page }
            try Self.write(payload, sink: jsonSink)
        } else if let values = value as? [[String: Any]] {
            table(values)
        } else if let data = value as? [String: Any], let values = data["items"] as? [[String: Any]] {
            print([data["date"] as? String ?? "", data["timeZone"] as? String ?? "",
                   (data["sources"] as? [String] ?? []).joined(separator: ", ")].joined(separator: "  "))
            table(values)
        } else if let data = value as? [String: String] {
            for name in data.keys.sorted() { print("\(name)\t\(field(data[name] ?? ""))") }
        } else {
            try Self.write(value, pretty: true)
        }
        if !input.flag("json"), let next = page["nextOffset"] as? Int {
            print("More results available with --offset \(next).")
        }
    }

    private static func write(_ value: Any, pretty: Bool = false, sink: ((Data) -> Void)? = nil) throws {
        var options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]
        if pretty { options.insert(.prettyPrinted) }
        let data = try JSONSerialization.data(withJSONObject: value, options: options)
        if let sink { sink(data) } else { print(String(decoding: data, as: UTF8.self)) }
    }

    private func field(_ text: String) -> String {
        text.components(separatedBy: .controlCharacters.union(.newlines)).joined(separator: " ")
    }

    private func table(_ rows: [[String: Any]]) {
        guard !rows.isEmpty else { print("No matching items."); return }
        let defaults = ["source", "kind", "start", "end", "due", "completed", "title", "id", "writable", "isDefault"]
        let keys = input.fields.isEmpty ? defaults.filter { key in rows.contains { $0[key] != nil } } : input.fields
        print(keys.joined(separator: "\t"))
        for row in rows {
            print(keys.map { key in
                guard let value = row[key] else { return "" }
                if let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return String(n.boolValue) }
                return field(String(describing: value))
            }.joined(separator: "\t"))
        }
    }

    static func fail(_ error: CLIError, asJSON: Bool) -> Never {
        if asJSON {
            do {
                try write(["schemaVersion": 1, "ok": false, "error": ["code": error.code, "message": error.message]])
            } catch {
                print(#"{"schemaVersion":1,"ok":false,"error":{"code":"INTERNAL_ERROR","message":"Encoding failed."}}"#)
            }
        } else {
            FileHandle.standardError.write(Data("Error [\(error.code)] \(error.message)\n".utf8))
        }
        Darwin.exit(error.code == "INVALID_ARGUMENT" ? 2 : 1)
    }
}
