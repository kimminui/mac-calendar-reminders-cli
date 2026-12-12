# Contributing to macagenda

Bug reports, documentation fixes, tests, and code changes are welcome. For a new command or a change to JSON output, consider opening an issue first with an example of how you would use it.

## Build and test

Fork `mac-calendar-reminders-cli`, clone your fork, and create a branch from `main`. On macOS 14 or later with Swift 6 and Python 3, run these commands from the repository root.

```sh
swift build -Xswiftc -warnings-as-errors
Scripts/test.sh
swift build -c release
Tests/install-smoke.sh .build/release/macagenda
.build/release/macagenda doctor --json
```

The default suite uses synthetic records and unsaved EventKit objects. It also checks the CLI's response and error streams and compares the examples in the skill with the command catalog. The installer test uses a temporary home and checks that unmanaged files and the write journal survive. The diagnostics command only inspects the permission state.

See [architecture](docs/ARCHITECTURE.md) for module responsibilities. Use fixed dates, explicit time zones and a unique temporary journal. Keep platform calls in AgendaEventKit and exercise the core against a fake repository. For new commands, update the catalog, implementation, [CLI specification](docs/CLI_SPEC.md), [feature matrix](docs/CAPABILITIES.md) and [skill](skills/apple-agenda/SKILL.md) together.

## Optional live integration test

**This test saves and deletes real entries.** Only use a disposable macOS account with no personal or shared data, after explicitly authorizing both services for the test runner. Create one empty calendar and one empty reminder list, both named `macagenda-test`. Confirm they are writable and obtain their exact identifiers from `calendar list` and `reminder-list list` in that account. Replace both placeholders below.

```sh
MACAGENDA_LIVE_TESTS=1 \
MACAGENDA_TEST_CALENDAR_ID='isolated-calendar-id' \
MACAGENDA_TEST_LIST_ID='isolated-list-id' \
Scripts/test.sh
```

The test preflights both IDs and names before creating uniquely titled entries. It edits their notes, completes and reopens the reminder, and attempts to remove only those entries after rechecking identity. It never requests permission. Access granted to an installed CLI may differ from test-runner access. If interrupted or verification fails, inspect both isolated containers for leftover test data. Keep these variables unset in CI and normal development.

For release review, follow the [packaging checklist](docs/RELEASE.md). Use a clean checkout and test the extracted archive before requesting a release.

## Open a pull request

- Keep the change focused. Explain the user-visible behavior and list the checks you ran.
- Add a regression test for a bug fix where practical. For date-related changes, check all-day entries and daylight saving transitions.
- Update help text and examples when a command changes. Call out changes to JSON fields and exit codes so people can update their scripts.
- Check your diff, logs, and screenshots for personal data before publishing. Replace real titles, notes, account names, email addresses, paths, and identifiers with fictional values.

Push the branch to your fork and open a pull request against `main`. If you could only test part of the change, mention what still needs verification.
