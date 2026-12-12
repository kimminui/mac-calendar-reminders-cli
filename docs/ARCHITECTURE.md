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
