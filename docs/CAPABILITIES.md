# Capability matrix

The `macagenda` executable uses public EventKit APIs on macOS 14 and later. It reports its feature set without reading calendar contents.

```sh
macagenda capabilities --json
macagenda capabilities --fields conditional,unsupported --json
macagenda schema --command 'reminder update' --json
```

`supported` describes implemented operations. `conditional` lists requirements that depend on the target, account, service or provider. `unsupported` identifies features callers should decline or refer to the relevant Apple app. These lists describe the binary. To determine whether a particular operation can proceed, check access, read the target and preview the proposed change. See the [CLI contract](CLI_SPEC.md) for exact inputs and results.

## Implemented operations

| Area | What macagenda supports | Constraints |
| --- | --- | --- |
| Access | Diagnose the execution host, inspect both service states and request one service at a time. | [Full access](https://developer.apple.com/documentation/eventkit/accessing-the-event-store) is required per service for data commands, including previews. Write-only event access cannot support lookup and verification. |
| Calendars and reminder lists | List, search by title using `list --query`, get by ID, create, rename, recolor and delete. Read source, default, color and modification flags. | Creation depends on the selected account. The CLI rejects birthday and subscription sources. Other providers can reject a save. Deleting a container can remove its contents across devices. |
| Daily agenda | Combine overlapping events with reminders due on a local day. Filter by service and container IDs. Optionally include completed reminders. | Undated reminders are excluded. A missing requested permission fails the combined query. |
| Events | List occurrences, get, search, create, update, delete and move to another writable calendar. Support title, start, exclusive end, all-day dates, zone, location text, notes, URL, alarms and repetition. | New timed events need instants with offsets. Floating events already in the store are interpreted in the query zone. An account can restrict edits to individual meetings or moves between sources. |
| Conflicts | Find overlapping events in selected calendars. Include availability values `busy`, `tentative`, `unavailable` and `unsupported`. | Excludes canceled, free and zero-duration events. A clear result covers only the queried local data. No attendee availability lookup, booking lock or automatic rescheduling. |
| Reminders | List, get, search, create, update, delete, move between writable lists, complete and reopen. Read completion date. Support title, notes, URL, priority, start, due, alarms and repetition. | Completion state is explicit. The CLI leaves the completion timestamp to EventKit. A completion, move or deletion may also affect subtasks or later repetitions. |
| Reminder filters | All, completed, incomplete, overdue or undated. Apply days and ranges to the due field. | Date-only reminders become overdue after their due day. Timed reminders become overdue after their due instant. No completion-date range filter. |
| Time alarms | Read and replace a set of absolute instants or nonpositive offsets in seconds. | Relative reminder alarms need a start or due. Accounts may restrict alarm counts and types. A saved alarm cannot confirm that a device displayed a notification. |
| Simple recurrence | Read and write one daily, weekly, monthly or yearly rule with optional interval and occurrence count. | A repeating reminder needs a due date. Repeating event writes require the original occurrence and scope. A change to an existing rule requires future scope. |
| Agent interface | JSON input via stdin or argument, compact JSON output, schema discovery, field selection, ordered results, offset pagination and structured errors. | Pagination limits the returned page. Large or broad queries can still fetch many records. A later page can reflect intervening changes. |
| Mutation safeguards | Preview, ID and revision checks, explicit field removal, delete confirmation, local read-back and optional keyed creates. | A preview runs local checks. A verified result covers local state. Remote sync, notifications, concurrent writers and provider side effects remain outside that guarantee. |

### Which record can I change?

An [EventKit calendar](https://developer.apple.com/documentation/eventkit/ekcalendar) holds either events or reminders. macagenda calls a reminders container a `reminder-list`.

- `writable` reflects [permission to change contents](https://developer.apple.com/documentation/eventkit/ekcalendar/allowscontentmodifications). For moves, both the current and destination containers must allow changes.
- [Immutability](https://developer.apple.com/documentation/eventkit/ekcalendar/isimmutable) protects the container itself. An immutable container can still accept new items when `writable` is true. macagenda requires a writable, mutable container for rename, recolor and deletion.
- Local IDs can change after a [full sync](https://developer.apple.com/documentation/eventkit/ekcalendaritem/calendaritemidentifier) or move. Refresh the target and keep its new ID and revision. A matching title cannot establish identity.

### Time and recurrence boundaries

- macOS permits a [reminder due date](https://developer.apple.com/documentation/eventkit/ekreminder/duedatecomponents) without a start date. Apple's iOS requirement differs. macagenda accepts date-only, floating and fixed reminder times. Start and due can carry different stored zones. The record's single `timeZone` field prefers the due zone, then the start zone.
- EventKit [limits an events predicate to four years](https://developer.apple.com/documentation/eventkit/ekeventstore/predicateforevents%28withstart%3Aend%3Acalendars%3A%29). macagenda splits long periods into shorter windows, removes duplicates and applies the requested boundaries. Prefer narrow queries for dense series.
- An event's [original occurrence date](https://developer.apple.com/documentation/eventkit/ekevent/occurrencedate) may differ from its displayed start. The CLI tries an exact ID lookup, then searches within two days on either side of the original instant for the exact occurrence. A detached event moved far away may be unresolvable. Stop if identity is uncertain.
- [EventKit event spans](https://developer.apple.com/documentation/eventkit/ekspan) map to `this` and `future`. The latter includes the selected occurrence. There is no independent all-history scope. To affect a series from its beginning, first establish its original first occurrence and the user's intended scope.

## Unsupported features

The distinction below matters when choosing a fallback. Some Apple app concepts lack a documented field in the public model used here. Others have public APIs outside this CLI's implemented subset.

| Feature | Boundary |
| --- | --- |
| Subtasks | The public [reminder](https://developer.apple.com/documentation/eventkit/ekreminder) and [calendar item](https://developer.apple.com/documentation/eventkit/ekcalendaritem) models used here expose no parent-child editor. A flat result cannot establish whether a reminder has children. |
| Tags and flagged status | No native tag or flag fields in this CLI. Keywords and priority have different semantics. |
| Sections | No section membership, creation, ordering or manual list reordering. |
| Smart-list definitions | No creation, editing or enumeration of saved smart-list rules. Query filters are temporary. |
| Attachments | No file or photo upload, retrieval, enumeration or removal. The URL field stores a link. |
| Sharing and assignment | No participant management, list sharing, permission changes or assigning reminders. An existing shared item may still be readable or writable. |
| Invitations | Apple allows reading [participant information](https://developer.apple.com/documentation/eventkit/ekparticipant) but restricts adding and modifying participants. macagenda omits attendee data and offers no invite or RSVP command. |
| Complex recurrence editing | EventKit describes [richer rule patterns](https://developer.apple.com/documentation/eventkit/ekrecurrencerule) and supports [one rule per item](https://developer.apple.com/documentation/eventkit/ekcalendaritem/recurrencerules). Weekday sets, positional rules, date-based repeat ends and unrecognized combinations appear as `custom`. The CLI blocks replacing or clearing a custom rule. |
| Location alarms and other custom alarms | EventKit exposes [geofences](https://developer.apple.com/documentation/eventkit/ekalarm/structuredlocation) and [other alarm actions](https://developer.apple.com/documentation/eventkit/ekalarm). macagenda marks unrepresented alarms `custom` and blocks replacement or removal of an alarm set containing one. Event location text cannot create a geofence. |
| Reminder occurrence scope | Reminders support completion and a repeat rule. They have no `--occurrence` or `--scope` selector in this CLI. |
| Account management | No adding or removing accounts, changing account credentials, setting the system default, configuring subscriptions or forcing sync. |
| Background scheduler | A command runs once and exits. An agent or external scheduler must initiate any later check. No GUI scripting, persistent server or background monitoring is installed. |

Omitted fields are preserved by applying a patch to the existing EventKit object. Provider-side changes can still occur. Avoid simulating unsupported features with title or note conventions unless the user explicitly asks for that convention.

## Deployment and verification

The target is a local macOS executable. The [release guide](RELEASE.md) covers Intel and Apple Silicon packaging, signing and host-specific privacy permissions. An agent needs a local command runner and the appropriate grants. See [agent integration](AGENT_INTEGRATION.md) for setup.

Synthetic tests cover the CLI contract and domain behavior. They cannot certify an account provider, an agent host, device notification delivery or every OS and architecture combination. [Security and recovery](SECURITY.md) explains what to do after a lost response, uncertain save or conflicting revision.
