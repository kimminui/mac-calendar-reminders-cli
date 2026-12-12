# Contributing to macagenda

Bug reports, documentation fixes, tests, and code changes are welcome. For a new command or a change to JSON output, consider opening an issue first with an example of how you would use it.

## Build and test

Fork `mac-calendar-reminders-cli`, clone your fork, and create a branch from `main`. On macOS 14 or later with a Swift 6 toolchain, run these commands from the repository root.

```sh
swift build
Scripts/test.sh
swift run macagenda doctor --json
```

Use `doctor` to check permission status locally. Unit tests should work without access to Calendars or Reminders. Use synthetic fixtures with fixed dates and explicit time zones. For manual EventKit checks, use a dedicated test calendar or list with made-up entries.

## Open a pull request

- Keep the change focused. Explain the user-visible behavior and list the checks you ran.
- Add a regression test for a bug fix where practical. For date-related changes, check all-day entries and daylight saving transitions.
- Update help text and examples when a command changes. Call out changes to JSON fields and exit codes so people can update their scripts.
- Check your diff, logs, and screenshots for personal data before publishing. Replace real titles, notes, account names, email addresses, paths, and identifiers with fictional values.

Push the branch to your fork and open a pull request against `main`. If you could only test part of the change, mention what still needs verification.
