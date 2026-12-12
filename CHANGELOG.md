# Changelog

## 1.0.0 candidate · Unreleased

### Calendar and Reminders

- Browse and manage calendars, lists, events and reminders by identifier. Search by date and keyword, check event conflicts, move entries and complete or reopen reminders.
- Handle all-day events, time zones, floating reminder dates, time alarms, simple recurrence rules and explicit occurrence scope for repeating events. See [capability limits](docs/CAPABILITIES.md).
- Preview changes, clear individual fields, guard against stale revisions and require confirmation on deletes. Verify writes with a new EventKit store. Persist keyed create receipts and stop on uncertain outcomes.

### CLI and agents

- Discover commands through `schema`, `capabilities` and command help. Accept JSON from stdin. Select output fields and page through deterministic results.
- Keep `calendars`, `lists`, `agenda`, `doctor`, `auth status` and `auth request` with the v1 JSON envelope. New collection commands return up to 100 records by default. Legacy collections retain their original unpaged default.
- Replace the read-only skill with a separate local-agent workflow and tested command examples. Document per-host permissions, external content handling and recovery.

### Development and distribution

- Separate AgendaCore, AgendaEventKit and MacAgenda. Share option definitions across input parsing, validation, help and discovery. Remove the external parser dependency.
- Add isolated fixtures, explicit opt-in live testing, installer checks, universal macOS packaging, checksums and a tag-triggered draft release workflow.
- The local build uses ad hoc signing by default. Developer ID distribution, notarization and publication remain separate release steps.

## 0.1.0-dev · Initial implementation

- Read one day of events and due reminders with calendar and list filters, inspect permissions and emit v1 JSON.
