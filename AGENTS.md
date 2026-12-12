# Working on macagenda

The Swift package targets macOS 14 and later. Read [the architecture](docs/ARCHITECTURE.md) before moving responsibilities. The [apple-agenda skill](skills/apple-agenda/SKILL.md) is for operating the installed CLI. These instructions are for contributors.

## Local checks

Run these from the checkout on a Mac with Swift 6 and Python 3.

```sh
swift build -Xswiftc -warnings-as-errors
Scripts/test.sh
swift build -c release
Tests/install-smoke.sh .build/release/macagenda
git diff --check
```

- Use fixed instants, explicit zones, fake stores and unique temporary directories. Keep live tests disabled in automation. Never request permission, inspect personal entries or change the user's calendar for a development check.
- Prefer `Scripts/test.sh` so the CLI smoke tests and skill examples run alongside Swift Testing. It supplies missing framework search paths on supported standalone Command Line Tools installations.
- Exercise changed commands through `MacAgendaTests` and the shared catalog. Use diagnostics or synthetic inputs for shell checks. Even a dry run can read private information.

## Invariants

- Keep EventKit imports and native object lifetimes in AgendaEventKit. Use Swift 6 isolation and Sendable value types. Keep permissions per service and authorization prompts explicit.
- Preserve the legacy reader, aliases, versioned envelopes and exit codes. Add options to the catalog, validation, dispatcher and tests together. Update both READMEs, the relevant docs and the skill when the user-facing contract changes.
- A failed lookup never establishes absence. Resolve exact IDs and revisions before editing. Preserve omitted fields, enforce explicit repeat scope and deletion confirmation, and verify local results after saving.
- Never automatically retry an uncertain write, erase pending receipts or log raw EventKit errors. See [security and recovery](docs/SECURITY.md).
- Keep local build products, test IDs, credentials, receipts and personal logs out of commits. Report untested Mac, host and provider behavior in the PR. A version tag can trigger the draft release workflow.
