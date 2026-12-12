import Foundation

extension Mutation {
    /// Preview only the requested patch. System-generated IDs and revisions are
    /// deliberately empty for a proposed create. A delete shows the original.
    func preview(_ current: AgendaRecord?) -> AgendaRecord {
        var result = current ?? AgendaRecord(kind: kind, id: "", title: "", writable: true, revision: "")
        if let value = values["title"] { result.title = value }
        if let value = values["color"] { result.color = value }
        if let value = values["containerID"] { result.containerID = value }
        if let value = values["sourceID"] { result.sourceID = value }
        if let value = values["timeZone"] { result.timeZone = value }
        if let value = values["allDay"] { result.allDay = value == "true" }
        if touches("notes") { result.notes = values["notes"] }
        if touches("location") { result.location = values["location"] }
        if touches("url") { result.url = values["url"] }
        if touches("alarms") { result.alarms = alarmValues }
        if touches("recurrence") {
            result.recurrence = values["recurrence"]
            result.recurring = !clear.contains("recurrence")
        }
        if touches("priority") { result.priority = values["priority"].flatMap(Int.init) ?? 0 }
        if touches("start") { result.start = values["start"] }
        if touches("end") { result.end = values["end"] }
        if touches("due") {
            result.due = values["due"]
            result.allDay = result.due.map(Temporal.isDay)
        }
        if action == .complete { result.completed = true }
        if action == .reopen {
            result.completed = false
            result.completionDate = nil
        }
        return result
    }

    /// Compare the fresh store result to written fields. The store may re-key
    /// a moved item, normalize UTC offsets or reorder an array of alarms.
    func matches(_ actual: AgendaRecord) -> Bool {
        guard actual.kind == kind, !actual.id.isEmpty else { return false }
        if action == .complete { return actual.completed == true }
        if action == .reopen { return actual.completed == false && actual.completionDate == nil }
        let wanted = preview(nil)
        if touches("title"), wanted.title != actual.title { return false }
        if touches("sourceID"), wanted.sourceID != actual.sourceID { return false }
        if touches("containerID"), wanted.containerID != actual.containerID { return false }
        if touches("color"), wanted.color != actual.color?.uppercased() { return false }
        if touches("location"), wanted.location != actual.location { return false }
        if touches("notes"), wanted.notes != actual.notes { return false }
        if touches("url"), wanted.url != actual.url { return false }
        if touches("priority"), wanted.priority != actual.priority { return false }
        if touches("allDay"), wanted.allDay != actual.allDay { return false }
        if touches("alarms"), (wanted.alarms ?? []).sorted() != (actual.alarms ?? []).sorted() { return false }
        if touches("recurrence"), wanted.recurrence != actual.recurrence { return false }
        if let expected = wanted.timeZone, kind == .event || touches("due") {
            guard let received = actual.timeZone,
                  TimeZone(identifier: expected) == TimeZone(identifier: received) else { return false }
        }
        if touches("start"), !sameTime(wanted.start, actual.start) { return false }
        if touches("end"), !sameTime(wanted.end, actual.end) { return false }
        if touches("due"), !sameTime(wanted.due, actual.due) { return false }
        return true
    }

    private func sameTime(_ requested: String?, _ received: String?) -> Bool {
        guard let requested, let received else { return requested == received }
        if Temporal.isDay(requested) || Temporal.isDay(received) { return requested == received }
        if requested.utf8.count == 19 && values["timeZone"] == nil { return requested == received }
        guard let zone = try? DateText.zone(values["timeZone"]),
              let expected = try? Temporal.date(requested, in: zone),
              let observed = try? Temporal.instant(received) else { return false }
        return expected == observed
    }
}
