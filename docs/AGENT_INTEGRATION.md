# Use macagenda from a local agent

The CLI runs in a Mac user session. The optional [apple-agenda skill](../skills/apple-agenda/SKILL.md) provides decision rules, examples and recovery steps. No MCP server or GUI automation is needed. The host decides when to run the skill and whether to allow each command.

**Verification status** — The following host setup instructions are based on vendor documentation. End-to-end use through Dots, Codex and Claude Code has not been verified by this project. Host versions, plans, workspace policy, sandboxing and macOS permissions can change what works.

## Install the executable

From a reviewed source checkout on the Mac containing the user's data, build and install the command. The default install location is `$HOME/.local/bin/macagenda`.

```sh
swift build -c release
Scripts/install.sh
export PATH="$HOME/.local/bin:$PATH"
macagenda doctor --json
macagenda auth status --json
```

The PATH example applies to this shell. Desktop hosts can use a different environment. Give the host the absolute path to the installed binary, or configure its local PATH. The installer handles the executable. Follow one of the next sections to add the skill and its entire `references` directory separately. The copy examples skip an existing installation. Review any old copy before replacing it.

## Codex

[Codex's local skill discovery](https://developers.openai.com/codex/skills/) supports a user-level directory and project-specific `.agents/skills/` directories. From the repository root, install for the current user with these commands.

```sh
mkdir -p "$HOME/.agents/skills"
test -e "$HOME/.agents/skills/apple-agenda" || cp -R skills/apple-agenda "$HOME/.agents/skills/"
```

Start a local Codex session on the Mac. In the CLI or IDE, use `/skills` to check discovery or mention `$apple-agenda`. Ask it to run the diagnostics below. A cloud task alone cannot access the Mac's EventKit store.

## Claude Code

[Claude Code skills](https://code.claude.com/docs/en/skills) can be personal or project-specific. Use the following personal installation from the repository root, or place the folder in a trusted project's `.claude/skills/` instead.

```sh
mkdir -p "$HOME/.claude/skills"
test -e "$HOME/.claude/skills/apple-agenda" || cp -R skills/apple-agenda "$HOME/.claude/skills/"
```

Start a local Claude Code session and invoke `/apple-agenda` with a request to run diagnostics only. Keep shell permissions scoped to the task. Installing a skill does not grant command execution or access to personal data.

## ChatGPT Dots

1. Install the executable on the desired Mac. Set up the Codex skill above for local tasks that use Codex. If your workspace supports [ChatGPT skill uploads](https://help.openai.com/en/articles/20001066-skills-in-chatgpt), use **Plugins → Skills → Add → Upload from your computer** with a reviewed skill package containing only `apple-agenda` and its references. Skill availability and syncing vary by product.
2. In the ChatGPT desktop app on that Mac, open the dot's profile. Under **Computers**, choose **Your computer → Allow access** and review the confirmation. [OpenAI's Dots setup guidance](https://help.openai.com/en/articles/20001530-getting-started-with-your-dot) describes local skills and local Work or Codex tasks. Keep the Mac online with the desktop app open.
3. Ask the dot to use the connected Mac, explicitly select the local skill or delegate to a local Codex task and run the diagnostics below. Verify that the task actually runs on that Mac. If the skill is unavailable or the host cannot run the executable, report that limitation. Uploading instructions alone does not connect the local computer.

## Verify each host before use

Ask the agent to run these commands locally and return only the version, time zone and permission states.

```sh
macagenda doctor --json
macagenda auth status --json
macagenda schema --command 'reminder list' --json
```

Check the reported version against the installed binary and confirm the host's local task context. The first two commands inspect permissions without requesting access. An approved service should report `fullAccess`. [Apple EventKit](https://developer.apple.com/documentation/eventkit/accessing-the-event-store) requires full access even for reads. During explicit setup, request only the service the user wants to enable.

```sh
macagenda auth request events --json
macagenda auth request reminders --json
```

macOS can attribute the permission request to the execution host. Check System Settings → Privacy & Security → Calendars or Reminders, then run the status check again through that same host. If access remains unavailable, check host policy and sandbox restrictions. Do not bypass privacy controls or assume that approval in Terminal applies elsewhere.

For a user-approved smoke test, supply a dedicated test calendar's real ID and use synthetic details. First preview the change. Confirm the preview identifies the intended calendar and returns `dryRun: true` and `verified: false`. No real write is needed to check this route.

```sh
macagenda event create --calendar-id cal-demo --title 'Preview only' --start 2027-04-12 --end 2027-04-13 --idempotency-key demo-preview-1 --dry-run --json
```

## Recurring work and privacy

For recurring source checks, configure a schedule in the host, define trusted sources and limit write authority to specified targets. Follow the [monitoring workflow](../skills/apple-agenda/references/workflows.md). Keep approvals for deletions and resolve uncertain outcomes across runs before attempting another creation.

The host may transmit command output to its provider or retain conversation history. Use `--fields`, small result sets and JSON stdin to limit exposure. Never upload local receipts, credentials, real calendar exports or private logs as skill resources. Remove the installed skill folder through the host's manager or from the installation location when retiring the integration. Uninstalling the binary and revoking host access are separate actions.
