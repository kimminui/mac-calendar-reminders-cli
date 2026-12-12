# Command examples

Use the installed schema as the source of truth. The IDs, revisions, titles, dates and keys below are synthetic. Each example is independent. All write examples are previews. Replace the values with verified inputs, then follow the skill's approval steps before applying a change.

## Discovery and access

```sh
macagenda schema --json
macagenda schema --command 'reminder list' --json
macagenda auth request events --dry-run --json
macagenda auth request reminders --dry-run --json
```

To read one day, use the combined agenda or add `--only events` or `--only reminders`. Agenda entries use `start` for reminder due dates. Detailed reminder records distinguish `start` from `due`. The legacy plural aliases return compact container summaries.

```sh
macagenda agenda --date 2027-04-12 --tz Asia/Seoul --fields kind,title,start,end --json
macagenda calendars --json
macagenda lists --json
```

## Calendars and lists

Select the destination by account and ID. `writable` describes the contents. Check `immutable` for changes to the container itself. An omitted source or destination uses the service default. Verify that default before relying on it.

```sh
macagenda calendar list --fields id,title,sourceID,source,writable,immutable,isDefault --json
macagenda calendar get --id cal-demo --json
macagenda calendar create --title 'Training' --source-id account-demo --color '#2455AA' --idempotency-key create-cal-demo --dry-run --json
macagenda calendar update --id cal-demo --revision rev-demo --title 'Workshops' --dry-run --json
macagenda calendar delete --id cal-demo --revision rev-demo --dry-run --json
macagenda reminder-list list --fields id,title,source,writable --json
macagenda reminder-list get --id list-demo --json
macagenda reminder-list create --title 'Reading' --idempotency-key create-list-demo --dry-run --json
macagenda reminder-list update --id list-demo --revision rev-demo --color '#8B4F33' --dry-run --json
macagenda reminder-list delete --id list-demo --revision rev-demo --dry-run --json
```

## Events

Use `--date` for one day or `--from` and `--to` together for a half-open interval. Event list and search default to today. Calendar filters limit coverage. Conflicts exclude events explicitly marked free. A match cannot establish other participants' availability.

```sh
macagenda event list --calendar-id cal-demo --from 2027-04-01 --to 2027-05-01 --tz Asia/Seoul --fields id,title,start,end,occurrence,revision --json
macagenda event search --query 'Workshop' --date 2027-04-12 --json
macagenda event get --id event-demo --occurrence 2027-04-12T01:00:00Z --json
macagenda event conflicts --from 2027-04-12T10:00:00+09:00 --to 2027-04-12T11:00:00+09:00 --json
macagenda event create --calendar-id cal-demo --title 'Workshop' --start 2027-04-12T10:00:00+09:00 --end 2027-04-12T11:00:00+09:00 --tz Asia/Seoul --alarm -900 --recurrence weekly:1:4 --idempotency-key workshop-demo --dry-run --json
macagenda event create --title 'Holiday' --start 2027-04-12 --end 2027-04-13 --idempotency-key holiday-demo --dry-run --json
macagenda event update --id event-demo --revision rev-demo --occurrence 2027-04-12T01:00:00Z --scope this --location 'Room 3' --dry-run --json
macagenda event move --id event-demo --revision rev-demo --calendar-id cal-other --dry-run --json
macagenda event delete --id event-demo --revision rev-demo --occurrence 2027-04-12T01:00:00Z --scope future --dry-run --json
```

Use the original occurrence timestamp even after an occurrence moves. For a non-repeating event, omit both occurrence and scope. Use date-only endpoints for all-day events and include the next day's date as the exclusive end of a single-day event.

## Reminders

Without a period, reminder list and search include undated items. Status choices are `all`, `incomplete`, `completed`, `overdue` and `undated`. Dates filter the due field. A floating local time has seconds but no offset or named zone. A repeating reminder requires a due date. Priority ranges from 0 for none to 1 for highest and 9 for lowest.

```sh
macagenda reminder list --status incomplete --limit 20 --fields id,title,due --json
macagenda reminder list --status undated --list-id list-demo --json
macagenda reminder search --query 'Book' --status overdue --json
macagenda reminder get --id reminder-demo --fields id,title,due,completionDate,revision --json
macagenda reminder create --input '{"title":"Book return","list-id":"list-demo","due":"2027-04-12T10:00:00+09:00","priority":5,"alarm":["2027-04-12T00:00:00Z"],"idempotency-key":"book-demo"}' --dry-run --json
macagenda reminder update --id reminder-demo --revision rev-demo --due 2027-04-15 --clear notes --dry-run --json
macagenda reminder update --input '{"id":"reminder-demo","revision":"rev-demo","url":null}' --dry-run --json
macagenda reminder move --id reminder-demo --revision rev-demo --list-id list-other --dry-run --json
macagenda reminder complete --id reminder-demo --revision rev-demo --dry-run --json
macagenda reminder reopen --id reminder-demo --revision rev-demo --dry-run --json
macagenda reminder delete --id reminder-demo --revision rev-demo --dry-run --json
```

## Input and output

Use `--input -` to send one JSON object through a noninteractive stdin pipe. Use the option names without leading dashes, arrays for repeated options, integers for integer options and JSON booleans for flags. Keep `--input`, `--json` and `--confirm` on the command line. Do not repeat a field in flags and JSON. Omission preserves an existing value. A nullable field can be removed with JSON null or `--clear`.

Check top-level `schemaVersion` and `ok`. Lists return arrays in `data`. The daily agenda uses `data.items`. Follow top-level `page.nextOffset` with the same filters and `--offset` until it disappears. Read fresh state before mutation since a page is not a snapshot. Use `--fields` to minimize data. For writes, these are fields of the mutation result, such as `verified` and `record`.
