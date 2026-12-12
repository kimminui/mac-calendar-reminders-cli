# Capability boundaries

Check the installed CLI before making commitments.

```sh
macagenda capabilities --json
macagenda schema --command 'event create' --json
```

- **Calendar and reminder lists** support lookup, creation, metadata updates and deletion subject to account permissions. An immutable container may still accept new items. Subscribed or read-only sources can restrict edits.
- **Events** support overlap queries, conflict checks, search, creation, editing, moves and deletion. A series ID can refer to the first occurrence. Use the exact occurrence and scope for a repeated edit. Future scope includes the selected occurrence.
- **Reminders** support dated, undated, overdue, incomplete and completed queries, editing, moves, completion and reopening. A repeating reminder needs a due date. Reminder operations do not offer event occurrence scopes.
- **Time alarms** use an absolute instant or nonpositive seconds relative to the start. A relative reminder alarm needs a start or due date. A notification's actual delivery also depends on device settings.
- **Repeats** support a single simple rule. Use daily, weekly, monthly or yearly, with an optional positive interval and then a count. For example, `weekly:2:4` means four occurrences two weeks apart. Preserve custom rules and alarms.
- **Outside this CLI** are invitations, sharing and assignment, account setup, location alarms, complex recurrence editing, reminder subtasks, flags, tags, sections, smart-list definitions and attachments. Do not imitate these through title or note conventions unless the user explicitly requests that convention.
- **Execution** requires local access. The CLI does not schedule checks, browse external sites or control another application through its UI. A successful local save cannot establish remote sync or delivery to others.
