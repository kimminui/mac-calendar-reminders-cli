# Error recovery

Expect one JSON object on stdout with `--json`. Exit 0 is success, exit 2 means invalid input and exit 1 means a runtime error. On failure inspect `error.code`. If output is lost or malformed after a possible write, treat the result as uncertain.

| Error | Response |
| --- | --- |
| `INVALID_ARGUMENT` | Inspect the command schema and correct the input. Check dates, allowed fields, destination and mutually exclusive options. |
| `AUTH_FAILED`, `PERMISSION_REQUIRED` | Check access from the actual execution host. Explain which service needs user authorization. |
| `READ_ONLY` | Identify the target and the restriction. Get direction before changing the destination. |
| `NOT_FOUND` | A full sync or move may have changed an ID. Search again and verify identity. Never replace an item on this signal alone. |
| `CONFLICT` | Fetch the latest revision and compare the user's intended fields. Re-evaluate approval and preview again. |
| `SCOPE_REQUIRED` | Find the original occurrence and ask whether the change affects only it or it and future occurrences. |
| `CONFIRMATION_REQUIRED` | Show a deletion preview and obtain explicit permission for the affected target and scope. |
| `UNSUPPORTED_FEATURE` | Explain the limitation. Preserve existing provider-specific fields. |
| `IDEMPOTENCY_CONFLICT` | The key was associated with a different payload. Reconcile the original item and use update for changes. |
| `OUTCOME_UNKNOWN` | Stop automated writes. Re-read the destination and report uncertainty. Avoid bypassing the receipt with a new key. |
| `STATE_UNAVAILABLE` | Stop writes and report the private state storage problem. Preserve receipts and restrictive permissions. |
| `WRITE_BUSY` | Another local write holds the lock. If still authorized, check current state and retry once later with the same request and key. |
| `TIMEOUT`, `FETCH_FAILED` | Narrow a read and retry once when appropriate. Reconcile any write that might have begun. |
| `CANCELLED` | Respect the cancellation. If a write may have started, verify its outcome before another attempt. |
| `INTERNAL_ERROR` | Stop and report the command name and code with sensitive values removed. |

A verified create may return `replayed: true` for a previously saved result. A preview reports `verified: false`. The local journal cannot guarantee exactly-once delivery across computers, state loss or a crash between EventKit and receipt persistence.
