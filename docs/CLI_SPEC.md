# macagenda CLI contract

Run one command per process on macOS 14 or later. Place the command path first, then its arguments and options. For interactive help use `macagenda --help`, `macagenda event --help` or `macagenda event update --help`. Help and `macagenda --version` return text. For integrations, discover the installed commands before accessing user data.

```sh
macagenda schema --json
macagenda schema --command 'event update' --json
macagenda schema --command 'reminder list' --fields commands --json
macagenda capabilities --json
```

`schema` returns `version`, `commands[]`, `resources`, `accessStates`, `response`, `exitCodes` and `input`. Each command lists its path, description, positional `arguments`, `options`, `conditions`, `returns` and selectable `fields`. Argument and option entries specify the name, description, type, `required`, `repeatable`, `nullable` and allowed values where applicable. A command filter narrows the array to one exact path. Read `conditions` for requirements that depend on the record or other options. `capabilities` returns arrays named `supported`, `conditional` and `unsupported`. See the [capability matrix](CAPABILITIES.md) for the boundaries of each feature.

## Request format

All data commands accept `--json` for output and `--input` for input. These switches are independent.

- Pass `--name value` or `--name=value`. Use the latter for text starting with two dashes. A flag such as `--dry-run` takes no argument. A boolean option such as `--all-day` takes `true` or `false`.
- Supply one flat UTF-8 JSON object of at most 1 MiB as a literal or through `--input -`. For stdin, use a noninteractive pipe or redirected file, send EOF and finish within 15 seconds. Use stdin for private text to keep it out of process arguments.
- Use input names exactly as listed in the command schema, without the leading dashes. For instance, use `list-id` for a destination and `service` for the positional argument to `auth request`. Pass integers and booleans as JSON numbers and booleans. Dates, timestamps, IDs, alarms and other text are strings.
- Repeat a repeatable option on the command line or pass a nonempty array of values in JSON. A single scalar also works. Unknown keys, duplicate JSON names, duplicate nonrepeatable options and supplying the same field both ways are errors. Keep `--input`, `--json` and `--confirm` on the command line.
- Omit a field to preserve it on update. Clear a nullable field with JSON `null` or `--clear name`. Each field may be cleared once. Setting and clearing the same field in one operation is invalid.

```sh
macagenda reminder list --input '{"status":"incomplete","limit":20,"fields":"id,title,due"}' --json
macagenda reminder update --input '{"id":"demo-id","revision":"demo-revision","notes":null,"priority":5}' --dry-run --json
```

All examples use synthetic values. Reads and data previews require service access. Substitute IDs and revisions returned by your own authorized queries.

## Output and exit status

With `--json`, stdout contains one compact JSON object followed by a newline, including on command errors. Parse `schemaVersion` and `ok` before using the payload. The envelope version is independent of the executable version. Consumers should ignore unfamiliar additive fields. Absent optional properties are normally omitted.

A projected page of reminders might look like this.

```json
{"schemaVersion":1,"ok":true,"data":[{"id":"demo-id","title":"Return book"}],"page":{"offset":0,"count":1,"total":2,"nextOffset":1}}
```

A rejected request might return the following error.

```json
{"schemaVersion":1,"ok":false,"error":{"code":"INVALID_ARGUMENT","message":"Limit must be between 1 and 1000."}}
```

| Exit | Meaning |
| --- | --- |
| 0 | Success, including an empty collection or a preview |
| 1 | Runtime error, including permissions, missing targets, conflicts, uncertainty and cancellation |
| 2 | Invalid input, identified by `INVALID_ARGUMENT` |

Branch on `error.code`. Human-readable messages can change. The [error reference](../skills/apple-agenda/references/error-codes.md) describes recovery for each code. Without `--json`, output may be a table, key-value text or formatted JSON, and errors go to stderr.

### Field selection and pages

- `--fields id,title,due` selects unique, case-sensitive field names from the command's `fields`. Use a comma-separated string without spaces. Selection applies to each collection row, each `agenda` item or the top level of a single result, including `schema` and `capabilities`. Selection does not traverse nested objects.
- On mutations, `--fields id` still returns `dryRun`, `verified`, `replayed`, `warnings` and applicable `scope`. Selecting `record` includes the whole record and can expose private notes.
- Resource `list`, `search` and `conflicts` return arrays with a default limit of 100. `calendars`, `lists` and `agenda` default to all matches. Use `--limit` from 1 to 1000 and a nonnegative zero-based `--offset`, default 0.
- For limited results or a positive offset, top-level `page` reports the requested `offset`, returned `count` and filtered `total`. Repeat with the same filters and `--offset` set to `nextOffset` until that field disappears. Past the end, the result is empty.
- Filtering and sorting precede slicing. A limit bounds output size. The CLI can still fetch and sort the entire matching set. Pages are separate reads, so edits and sync can change their contents.

## Diagnostics and access

| Command | Shape of `data` and behavior |
| --- | --- |
| `doctor` | `version`, `os`, `timeZone` and both service states |
| `auth status` | `events` and `reminders` states without requesting access |
| `auth request events` or `auth request reminders` | One key for the requested service. With `--dry-run`, returns its current state without prompting. Otherwise requests full access when eligible and fails if access remains insufficient. |

States are `notDetermined`, `restricted`, `denied`, `writeOnly`, `fullAccess` and `unknown`. Reading, previewing or writing data requires `fullAccess` for each requested service. Only an explicit authorization request can prompt. A combined agenda fails if either service is unavailable. Use `--only` for an intentionally narrower query.

## Reads

| Command path | Inputs and result |
| --- | --- |
| `calendar list`, `reminder-list list` | Optional `--query`. Returns container records ordered by title and ID. |
| `calendars`, `lists` | Legacy summaries with `id`, `title`, `source`, `writable` and `isDefault`, ordered by source, title and ID. |
| `calendar get`, `reminder-list get`, `event get`, `reminder get` | Require `--id` and return one detailed record. `event get` accepts `--occurrence`. |
| `event list`, `event search` | Events overlapping the period, default today. Repeat `--calendar-id` to restrict the calendars. |
| `event conflicts` | Requires `--from` and `--to`. Excludes zero-duration events and events marked free. `--exclude-id` omits every match with that ID. Other event query filters still apply. |
| `reminder list`, `reminder search` | Defaults to all dates, undated reminders and both completion states. Use `--list-id` repeatedly to restrict lists. |
| `agenda` | `{date,timeZone,sources,items[]}` for `--date` or today. Includes overlapping events and incomplete reminders due that day. Use `--include-completed`, `--only events` or `--only reminders` as needed. Calendar and list filters are repeatable and must target an included service. |

`--query` is required for `search` and optional for resource lists and conflicts. Matching uses a case- and diacritic-insensitive substring in title, notes, location or URL where present. Container searches match titles. Item arrays sort by event start or reminder due, undated last, with title, ID and occurrence as tie breakers. Agenda places all-day items first and sorts timed values by instant, then uses start text, title and ID to break ties.

```sh
macagenda agenda --date 2027-04-12 --tz Asia/Seoul --fields kind,title,start,end --json
macagenda event conflicts --from 2027-04-12T10:00:00+09:00 --to 2027-04-12T11:00:00+09:00 --fields id,title,start,end,availability --json
macagenda reminder search --status overdue --query 'Book' --limit 10 --json
```

### Dates and ranges

Use one Gregorian `--date YYYY-MM-DD` or paired `--from` and `--to`. Ranges include the start and exclude the end. The end must be later. `--tz` selects a zone such as `Asia/Seoul` or `America/New_York`, defaulting to the system zone for queries. A day ends at the start of the next local day, including across daylight saving changes.

| Form | Example | Where accepted |
| --- | --- | --- |
| Date | `2027-04-12` | Single days, range boundaries, all-day event endpoints, reminder dates |
| Local clock | `2027-04-12T10:00:00` | Range boundaries and reminder dates. A reminder clock without `--tz` floats. |
| Instant | `2027-04-12T10:00:00+09:00` or `2027-04-12T01:00:00Z` | Range boundaries, timed event endpoints, reminder dates, absolute alarms and event occurrences |

Include whole seconds. Explicit offsets range from −14:00 to +14:00. An instant fixes the point in time even if `--tz` provides a different display or storage zone. Use an explicit offset for an ambiguous local time. New local inputs in skipped or repeated hours fail validation.

Event queries skip canceled events and include zero-duration events starting inside the range except for conflicts. Reminder dates filter `due`. `--status` accepts `all`, `completed`, `incomplete`, `overdue` or `undated`. Overdue requires an incomplete reminder whose timed due is before now or whose date-only due precedes today. Undated includes either completion state and cannot be combined with a range or day.

### Record fields

The `schema` response describes the detailed types in `data.resources`. Every detailed record carries `kind`, `id`, `title`, `revision` and `writable`. Treat identifiers and revisions as opaque strings.

| Record | Additional fields, when available |
| --- | --- |
| `calendar`, `reminder-list` | `sourceID`, `source`, `color`, `immutable`, `isDefault` |
| `event`, `reminder` | `containerID`, `start`, `timeZone`, `allDay`, `notes`, `url`, `alarms`, `recurring`, `recurrence` |
| `event` | `end`, `location`, `availability`, `occurrence` |
| `reminder` | `due`, `priority`, `completed`, `completionDate` |

Detailed query results display fixed times in the query zone. The `timeZone` field describes stored metadata. `get` reads the native representation. A reminder can have an independent start and due. `agenda.items` retains the legacy service names `events` and `reminders` for `kind`, with `id`, `containerID`, `title`, `start`, `allDay` and applicable `end`, `completed` or `occurrence`. For an agenda reminder, `start` means due.

## Mutations

`create`, `update` and `delete` apply to all four resources. `move` applies to items. `complete` and `reopen` apply to reminders. Add `--dry-run` to validate and preview without saving or reserving a key. The CLI performs an actual mutation when the flag is absent.

1. Read the target and destination. Existing targets require `--id`. Supply the latest `--revision` to reject intervening changes since your read. Without it, concurrent checks begin when the CLI reads the target. Choose writable containers explicitly when a default could change.
2. Preview the exact proposed change. Review `warnings` and the selected scope. A preview cannot establish provider acceptance. Every real delete requires `--confirm` in argv after approval. Removing a container can remove its contents on synced devices.
3. Apply the authorized request and inspect the returned ID and `verified`. Use the new record for subsequent actions. A move or detached occurrence can change identity.

### Write fields

| Operation | Inputs |
| --- | --- |
| All creates | Require nonblank `--title`. Use a distinct `--idempotency-key` per intended create and reuse it for the same request. |
| Calendar and list create or update | `--title`, `--color '#RRGGBB'`. Create also accepts `--source-id`, defaulting to the source of the service's default container. |
| Event and reminder create or update | `--title`, `--notes`, `--url`, `--start`, `--tz`, `--alarm` and `--recurrence`. URLs must be absolute HTTP or HTTPS without embedded credentials. |
| Event | Create requires `--start` and `--end`. Use two instants or two dates with an exclusive end. `--all-day true` or `false` must agree with the resulting endpoints. Omit `--tz` for all-day dates. `--location` stores text. |
| Reminder | Optional `--due` and `--priority`. Zero means no priority, 1 is highest and 9 is lowest. Start cannot follow the due instant or fall after the due day. Supply `--tz` only with a timed start or due. |
| Item destination | `--calendar-id` for events, `--list-id` for reminders. Optional on create if there is one default. Required for `move`. Use a separate move to change the destination. |
| `reminder complete`, `reminder reopen` | Set the completion state by ID. A reminder already in the requested state succeeds without a second save. |

An update needs at least one field to set or clear. Clearable event and reminder fields are `notes`, `url`, `alarm` and `recurrence`. Events also allow `location`. Reminders also allow `start`, `due` and `priority`. Clearing priority resets it to zero. Container fields cannot be cleared.

- **Time alarms.** Repeat `--alarm` to supply a replacement set of distinct absolute instants or signed 32-bit seconds at or before the start. Use `-900` for 15 minutes before. A relative reminder alarm needs a start or due date.
- **Repeats.** Use `daily`, `weekly`, `monthly` or `yearly` followed optionally by `:interval[:count]`. Interval defaults to 1. Count is optional. Both are positive signed 32-bit integers. A repeating reminder requires a due date. Existing `custom` alarms or recurrence rules prevent replacing or clearing the affected field.
- **Event identity.** An ID alone can resolve to the first occurrence. For a repeating or detached event, pass its original `--occurrence` and `--scope this` or `--scope future` on update, move or delete. Future includes the selected occurrence. Changing an existing repeat rule requires future scope. Omit both options for a nonrepeating event.

```sh
macagenda event create --title 'Workshop' --calendar-id demo-calendar --start 2027-04-12T10:00:00+09:00 --end 2027-04-12T11:00:00+09:00 --tz Asia/Seoul --alarm -900 --recurrence weekly:1:4 --idempotency-key demo-workshop --dry-run --json
macagenda event update --id demo-event --occurrence 2027-04-12T01:00:00Z --scope this --revision demo-revision --location 'Room 3' --dry-run --json
macagenda reminder delete --id demo-id --revision demo-revision --dry-run --json
```

### Mutation result and recovery

`data` contains `action`, `kind`, `dryRun`, `verified`, `replayed`, `warnings[]` and applicable `id`, `scope` and `record`. A projected preview can be as small as this.

```json
{"schemaVersion":1,"ok":true,"data":{"dryRun":true,"replayed":false,"verified":false,"warnings":[]}}
```

- A preview has `verified: false`. It shows a proposed record, or the original on delete. A create preview omits the result ID and uses empty strings for the proposed record's ID and revision. Provider defaults can be absent.
- A saved result has `verified: true` after a local check. A successful delete returns the target ID and omits `record`. Remote sync, notifications and every downstream effect remain outside this check.
- A keyed create can return `replayed: true` after rechecking the saved ID and supplied fields. Key protection is local to the journal. A preview does not test existing receipts. A different payload for the same key fails with `IDEMPOTENCY_CONFLICT`.
- On `OUTCOME_UNKNOWN` or a lost response, stop automatic writes and reconcile the destination. Changing keys can duplicate records. See [security and recovery](SECURITY.md) for lock behavior, timeout limits, receipt storage and the gap between an EventKit save and a durable receipt.

See the [agent command examples](../skills/apple-agenda/references/commands.md) for independent examples across all resources.
