"""Validate examples against live CLI metadata without executing their operations."""

import json
import pathlib
import shlex
import subprocess
import sys

root = pathlib.Path(__file__).resolve().parents[1]
binary = sys.argv[1] if len(sys.argv) > 1 else root / ".build/debug/macagenda"
skill = root / "skills/apple-agenda"
schema = json.loads(subprocess.check_output([binary, "schema", "--json"], timeout=10))
assert schema["ok"] and schema["schemaVersion"] == 1
commands = {x["command"]: x for x in schema["data"]["commands"]}
assert len(commands) == len(schema["data"]["commands"])
assert {"from", "to"} == {opt["name"] for opt in commands["event conflicts"]["options"] if opt["required"]}
assert not any("today" in rule for rule in commands["event conflicts"]["conditions"])
seen = set()
count = 0


def validate(command, args):
    spec = commands[command]
    fields = {opt["name"]: opt for opt in spec["options"] + spec["arguments"]}
    values = {}
    for arg in spec["arguments"]:
        values[arg["name"]] = [args.pop(0)]
    while args:
        name = args.pop(0)
        assert name.startswith("--")
        key = name[2:]
        opt = fields[key]
        value = True if opt["type"] == "flag" else args.pop(0)
        if key == "input":
            payload = json.loads(value)
            assert not any(k in ("confirm", "input", "json") for k in payload)
            for k, v in payload.items():
                assert k not in values
                values[k] = v if isinstance(v, list) else [v]
        else:
            values.setdefault(key, []).append(value)
    assert all(not opt["required"] or key in values for key, opt in fields.items())
    for key, entries in values.items():
        opt = fields[key]
        assert opt["repeatable"] or len(entries) == 1
        for value in entries:
            if value is None:
                assert opt["nullable"]
            if "allowed" in opt:
                assert value in opt["allowed"]
            if key == "fields":
                assert set(value.split(",")) <= spec["fields"].keys()
            if key == "command":
                assert value in commands
    if spec["returns"] == "MutationResult":
        assert values.get("dry-run") == [True] and "confirm" not in values


guides = [root / "docs" / name for name in ("AGENT_INTEGRATION.md", "CLI_SPEC.md", "CAPABILITIES.md")]
for path in sorted(skill.rglob("*.md")) + guides:
    for line_number, line in enumerate(path.read_text().splitlines(), start=1):
        if not line.startswith("macagenda "):
            continue
        tokens = shlex.split(line)[1:]
        command = " ".join(tokens[:2])
        if command not in commands:
            command = tokens[0]
        try:
            validate(command, tokens[len(command.split()):])
        except Exception as exc:
            raise AssertionError(f"{path.name}:{line_number} no longer matches the schema") from exc
        if skill in path.parents:
            seen.add(command)
        count += 1

assert seen == commands.keys(), commands.keys() - seen
for command in commands:
    result = subprocess.check_output([binary, *command.split(), "--help"], text=True, timeout=10)
    assert "USAGE: macagenda " + command in result
    for option in commands[command]["options"]:
        assert "--" + option["name"] in result
print(f"Verified {count} examples and {len(commands)} help pages against the CLI catalog.")
