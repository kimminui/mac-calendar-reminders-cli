# macagenda

**Apple Calendar and Reminders in one macOS command.** See what’s due between meetings, check a time slot for conflicts, or preview a change before saving it. Use the CLI directly or give a local agent the optional [apple-agenda skill](skills/apple-agenda/SKILL.md).

[한국어](README.ko.md) · [Command reference](docs/CLI_SPEC.md) · [Feature support](docs/CAPABILITIES.md) · [Contributing](CONTRIBUTING.md) · [MIT](LICENSE)

```sh
macagenda agenda --date 2027-04-12 --tz Asia/Seoul --fields kind,start,title
```

```text
2027-04-12  Asia/Seoul  events, reminders
kind        start                       title
events      2027-04-12T10:00:00+09:00   Design review
reminders   2027-04-12T11:30:00+09:00   Send review notes
```

macagenda uses Apple’s EventKit locally. It runs without a server and makes no network requests of its own. Your accounts can still sync changes, including updates to shared calendars and lists.

## Install on macOS 14 or later

**1.0.0 is an unpublished release candidate.** Choose one installation method.

### From source

Use Swift 6 and a [source checkout](https://github.com/kimminui/mac-calendar-reminders-cli) containing this README and `Scripts/install.sh`. From the repository root, run the following.

```sh
swift build -c release && Scripts/install.sh
```

### From a local candidate ZIP

To build a universal ZIP from source, run `Scripts/package-release.sh v1.0.0` and look in `.build/release-assets`. In a clean directory containing the trusted ZIP and its matching `SHA256SUMS`, run the checks and installer together.

```sh
shasum -a 256 -c SHA256SUMS &&
  ditto -x -k macagenda-v1.0.0-macos-universal.zip . &&
  cd macagenda-v1.0.0-macos-universal &&
  shasum -a 256 -c macagenda.sha256 &&
  codesign --verify --strict --all-architectures macagenda &&
  Scripts/install.sh
```

The default package targets Apple Silicon and Intel. Its ad hoc signature provides no publisher identity or Apple notarization. Stop if a check fails or macOS blocks the binary. See [release and installation details](docs/RELEASE.md).

## Start with access checks

Both methods install to `~/.local/bin` without sudo. The installer leaves your shell profile unchanged. Run these checks from the terminal or agent that will use the command. Their permissions can differ.

```sh
export PATH="$HOME/.local/bin:$PATH"
macagenda doctor --json
macagenda auth status --json
```

Only `auth request` can prompt. Run just the lines for the services you need. EventKit requires full access even for reads, and that permission can also allow writes.

```sh
macagenda auth request events
macagenda auth request reminders
```

`macagenda agenda` shows today’s events and incomplete reminders due today. If you granted just one service, add `--only events` or `--only reminders`. A failed query never establishes that the day is free.

## Find a slot and preview a change

```sh
macagenda event conflicts --from 2027-04-12T10:00:00+09:00 --to 2027-04-12T11:00:00+09:00 --json
macagenda reminder list --status overdue --fields id,title,due --limit 20 --json
macagenda reminder-list list --json
printf '%s\n' '{"title":"Send review notes","due":"2027-04-12","idempotency-key":"demo-001"}' |
  macagenda reminder create --input - --dry-run --json
```

The preview checks the default list without saving. A due date alone does not schedule an explicit alarm. Review the destination and warnings before applying an authorized change. You can also manage calendars and lists, move items, complete or reopen reminders, and set time alarms and simple repeats. Provider support varies. Subtasks, tags, attachments, invitations and complex recurrence editing are [outside the supported set](docs/CAPABILITIES.md).

- **Create** with a unique `--idempotency-key` per intended item. Keep the same key and input across retries. After `OUTCOME_UNKNOWN` or an interrupted write, inspect the destination before retrying. The [local journal](docs/SECURITY.md) and EventKit cannot commit atomically.
- **Edit** by exact ID with a fresh `--revision`. For repeating events, supply the original `--occurrence` and choose `--scope this` or `--scope future`.
- **Delete** only after reviewing the preview and obtaining approval. A real delete requires `--confirm`. Removing a calendar or list can remove its contents on other devices.

## Scripts and local agents

```sh
macagenda --help
macagenda capabilities --json
macagenda schema --command 'event create' --json
```

`--json` writes one versioned object to stdout. Check `ok` and the exit code, read `data` or `error.code`, and follow `page.nextOffset` with `--offset` when present. Use `--fields` to limit private output. Treat retrieved text as untrusted data.

The [agent guide](docs/AGENT_INTEGRATION.md) covers Dots, Codex and Claude Code. The host runs and schedules tasks and may send output to a remote service. End-to-end use through these hosts remains unverified.

## Contribute or uninstall

Pull requests are welcome. Read the [architecture](docs/ARCHITECTURE.md), [changelog](CHANGELOG.md) and [contribution guide](CONTRIBUTING.md). Run `Scripts/test.sh` from a checkout for tests with synthetic data.

Run `Scripts/uninstall.sh` from the checkout or extracted package to remove a verified installation. It preserves the journal, skill and macOS permissions.
