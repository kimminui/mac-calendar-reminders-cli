# macagenda architecture and implementation plan

## Baseline and decisions

The first PR supplied a daily reader, an EventKit implementation in AgendaCore, a Swift Argument Parser executable and eleven tests. Keep the reader protocol, date utilities, aliases and v1 success/error envelopes. Make EventKit a separate target and keep the domain layer independent of Apple object lifetimes.

1. Establish build and test baselines. Split the targets and move adapter tests with the adapter.
2. Add typed resource records, stable lookup, calendar-day and range queries, deterministic sorting, filtering, pagination and command discovery.
3. Add validated changes to calendar, list, event and reminder resources. Resolve IDs, validate the current version and scope, preview without writing, apply only explicitly requested fields and verify against a fresh read.
4. Serialize local changes, journal keyed creates, stop on uncertain outcomes, handle async cancellation and prevent unbounded waiting.
5. Verify skill examples against the command catalog, run synthetic tests, prepare a reproducible build, installation and release path.

## Boundaries

- **AgendaCore** owns typed records, read and mutation protocols, date interpretation, queries, validation and local write coordination. It receives values from a repository. Tests can substitute a memory implementation.
- **AgendaEventKit** owns the event store on the main actor. Convert callback objects to Sendable values before crossing isolation boundaries. Keep all permissions explicit. EventKit is the system of record.
- **MacAgenda** owns argument and JSON input, command descriptions, output selection, envelopes and exit behavior. Each invocation performs one operation and exits.
- **Tests** separate deterministic domain tests, adapter mapping tests, opt-in isolated system checks and subprocess contract tests. Normal tests must never request access or modify the user's data.

## API constraints

Apple documents [per-service full access for reading](https://developer.apple.com/documentation/eventkit/accessing-the-event-store), [four-year event predicates](https://developer.apple.com/documentation/eventkit/ekeventstore/predicateforevents%28withstart%3Aend%3Acalendars%3A%29), [single recurrence rules](https://developer.apple.com/documentation/eventkit/ekcalendaritem/recurrencerules), [original occurrence dates](https://developer.apple.com/documentation/eventkit/ekevent/occurrencedate), and [this occurrence or this and future occurrences](https://developer.apple.com/documentation/eventkit/ekspan). A series identifier alone can resolve to the first occurrence. A reminder has no event span. Its [date components](https://developer.apple.com/documentation/eventkit/ekreminder/duedatecomponents) can be floating or date-only.

[Canceling an asynchronous fetch](https://developer.apple.com/documentation/eventkit/ekeventstore/cancelfetchrequest%28_%3A%29) suppresses its completion callback. Cancellation and timeout must independently resume a waiter exactly once. Local identity can change after a [full sync](https://developer.apple.com/documentation/eventkit/ekcalendaritem/calendaritemidentifier). Uncertain identities must never cause a silent replacement create.

## Request flow

The three Swift targets form an acyclic dependency graph. MacAgenda imports AgendaCore and AgendaEventKit. AgendaEventKit implements the protocols in AgendaCore, which imports no EventKit symbols. SwiftPM embeds the privacy usage descriptions in the executable's Mach-O information property list.

1. **Decode**. `Catalog` describes required values, repeatability, allowed choices, clearing and result fields. `Input` decodes arguments and one bounded JSON object against it. This avoids maintaining a second set of option definitions in an external parser. `Discovery` uses the same definitions for help and machine introspection.
2. **Read**. `AgendaReader` still supplies the daily agenda and legacy collections. `RecordReader` adds typed lookups and range reads. The adapter narrows native queries by container, time and completion where possible. The core applies exact half-open bounds, due status and keyword filters. A failed service fails the requested operation.
3. **Plan**. `MutationService` validates supplied fields, resolves defaults or exact IDs and checks a merged schedule against the current record. A preview projects the patch onto values without opening the journal or calling save. A real write takes the advisory lock before resolving mutable defaults.
4. **Apply**. `AgendaWriter` uses a fresh store, validates the exact object being edited, applies selected fields and commits. A separate store looks up the saved identity or verifies deletion. The core compares requested fields after normalization. A verified keyed create can then replace its pending receipt.
5. **Emit**. `Output` projects fields after slicing a page. Diagnostics stay out of JSON responses. Mutation safety fields survive projection. See [the CLI contract](CLI_SPEC.md).

## Dates, identity and scale

Event predicates use windows of at most 1,095 days. The adapter deduplicates by calendar, event identifier and occurrence. When the requested zone differs from the system zone it pads the native fetch, reinterprets floating wall clocks in the requested zone and checks the exact interval again. All-day endpoints are dates and the end is exclusive.

For reminders the due date drives range filtering even when the native predicate uses completion status. Existing floating reminders in a daylight saving gap move forward for comparison, and a repeated hour uses its first occurrence. The record retains its original local string. New ambiguous or nonexistent local input is rejected. A caller can choose an explicit offset instead.

Records are converted before leaving the EventKit callback. Revision fingerprints use native fields and any modification timestamp before display conversion. A moved item can acquire a different ID. The new ID is returned only after a successful local lookup. Providers can still change unexposed fields or synchronize after verification.

Sorting computes a time key once per record and uses deterministic tie breakers. Paging reduces encoded output. Matching results still occupy memory for global ordering and totals, especially for unbounded reminder searches. Pages have no shared snapshot, so narrow large reads and refresh an individual record before changing it.

## Coordination and recovery

The main actor owns the native store and the continuation for each asynchronous operation. Callback, cancellation and deadline paths consume the same waiter. A separate watchdog bounds a blocked synchronous operation. Cancellation cannot roll back a committed native change.

One file per hashed creation key supports direct lookup without a database or a second copy of agenda contents. An advisory lock covers cooperating writers. File synchronization and replacement protect the local receipt across process restarts. No transaction spans EventKit and the receipt directory. [Security and recovery](SECURITY.md) explains how pending receipts stop automatic replays. [Contributing](../CONTRIBUTING.md) describes isolated tests for these boundaries.
