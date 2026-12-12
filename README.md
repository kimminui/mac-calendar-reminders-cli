# macagenda

**Apple Calendar and Reminders in one macOS command.** Read a day's events and due reminders from the terminal, or pass structured JSON to a script or local AI agent.

[한국어 안내](README.ko.md) · [Contributing](CONTRIBUTING.md) · [Agent skill](skills/apple-agenda/SKILL.md) · [MIT](LICENSE)

```sh
macagenda agenda --date 2026-12-14 --tz Asia/Seoul
```

```text
2026-12-14  Asia/Seoul  events, reminders
[ ]     2026-12-14                                              Return library books
event   2026-12-14T10:00:00+09:00 → 2026-12-14T10:30:00+09:00   Design review
[ ]     2026-12-14T15:00:00+09:00                              Pick up prints
```

This first version is read-only. It uses Apple's EventKit on the local Mac. It doesn't run a server or require a separate account. The CLI makes no network requests of its own. Your Mac still syncs its calendars and reminders according to your account settings.

## Build from source

Requires macOS 14 or later and a Swift 6 toolchain. Run these commands from a terminal on the Mac that holds your calendars.

```sh
git clone https://github.com/kimminui/mac-calendar-reminders-cli.git
cd mac-calendar-reminders-cli
swift build -c release
.build/release/macagenda doctor --json
```

For the rest of this session you can add the build directory to your path.

```sh
export PATH="$PWD/.build/release:$PATH"
macagenda --help
```

## Choose which services to authorize

`doctor` and `auth status` work without opening the permission dialog. Only `auth request` asks macOS for access. Request each service you want to read.

```sh
macagenda auth status
macagenda auth request events
macagenda agenda --only events

macagenda auth request reminders
macagenda agenda --only reminders
```

macOS requires [full access to read EventKit data](https://developer.apple.com/documentation/eventkit/accessing-the-event-store). This version provides no commands that change your data. If a request is denied, check **System Settings → Privacy & Security → Calendars** or **Reminders**. Check status from the same host app that will run the command. A terminal and an agent may have different access.

## Query a day

| Command | Result |
| --- | --- |
| `macagenda calendars --json` | Calendar IDs, titles, account names, writability and default status |
| `macagenda lists --json` | The same fields for reminder lists |
| `macagenda agenda` | Today's overlapping events and incomplete reminders due today |
| `macagenda agenda --date 2026-12-14 --tz Asia/Seoul --json` | One local calendar day in the specified time zone |
| `macagenda agenda --only events --calendar-id ID` | Events in the selected calendar |
| `macagenda agenda --only reminders --list-id ID --include-completed` | Reminders due that day in the selected list, including completed items |

Repeat `--calendar-id` or `--list-id` to select multiple containers. Each filter applies to its own service. Use `--only` to exclude the other service. An unknown ID fails the query. An unavailable requested service returns an error so a partial agenda cannot be mistaken for free time.

The day starts at local midnight and ends at the next day's start, excluding that endpoint. Canceled events and undated reminders are excluded. All-day dates use `YYYY-MM-DD`. Timed entries use ISO 8601 with an offset. A reminder's `start` is its due date or time. Including completed reminders can be slower because it reads the selected lists locally and filters by due date.

## Use from scripts and agents

Append `--json` to a command. Successful queries emit a single JSON object on stdout. For example, an empty day might look like this.

```json
{"schemaVersion":1,"ok":true,"data":{"date":"2026-12-14","timeZone":"Asia/Seoul","sources":["events","reminders"],"items":[]}}
```

Errors also use stdout in JSON mode. Human-readable errors go to stderr.

```json
{"schemaVersion":1,"ok":false,"error":{"code":"INVALID_ARGUMENT","message":"Use a valid date in YYYY-MM-DD format."}}
```

Exit codes are `0` for success, `1` for permission or runtime errors and `2` for invalid arguments. Treat identifiers as local references. Apple can change them during a full sync. Keep output private. Even a list name or event title can reveal personal information.

The optional [apple-agenda skill](skills/apple-agenda/SKILL.md) describes how to use the CLI from an agent that can execute commands on this Mac. The CLI works independently. Host-specific integration testing is still in progress.

## Contribute

Run `Scripts/test.sh` to execute the Swift tests and CLI smoke checks with synthetic data. See [CONTRIBUTING.md](CONTRIBUTING.md) for pull requests and privacy guidance.

Next milestones include range and text searches, safe previews for writes, recurrence-aware editing, and a feature matrix for capabilities outside EventKit. Contributions and reproducible examples are welcome.
