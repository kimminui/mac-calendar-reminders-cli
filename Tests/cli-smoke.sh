#!/bin/sh
set -eu

# Only diagnostics and invalid inputs. No calendar contents or prompts are needed.
exec python3 -I - "${1:-.build/debug/macagenda}" <<'PY'
import json
import re
import subprocess
import sys


def run(*args, status=0, stdin=None):
    result = subprocess.run(
        [sys.argv[1], *args], input=stdin, capture_output=True, text=True, timeout=10
    )
    assert result.returncode == status, (args, result.returncode)
    if status and "--json" not in args:
        assert not result.stdout and "INVALID_ARGUMENT" in result.stderr, args
    else:
        assert result.stdout and not result.stderr, args
    return result.stdout


def payload(*args, status=0):
    doc = json.loads(run(*args, "--json", status=status))
    assert doc["schemaVersion"] == 1 and doc["ok"] is (status == 0), args
    if status:
        assert doc["error"]["code"] == "INVALID_ARGUMENT", args
        assert doc["error"]["message"], args
    else:
        return doc["data"]


help_text = run("--help")
assert "macagenda" in help_text and re.search(r"^\s+agenda\s", help_text, re.MULTILINE)
version = run("--version").strip()
assert re.match(r"^\d+\.\d+\.\d+", version)
schema = payload("schema", "--fields", "commands", "--command", "event create")
assert list(schema) == ["commands"] and [c["command"] for c in schema["commands"]] == ["event create"]
caps = payload("capabilities", "--fields", "unsupported")
assert list(caps) == ["unsupported"] and "subtasks" in caps["unsupported"]

doctor = payload("doctor")
assert doctor["version"] == version
assert all(isinstance(doctor[k], str) and doctor[k] for k in ("os", "timeZone"))
access = payload("auth", "status")
states = {"notDetermined", "restricted", "denied", "writeOnly", "fullAccess", "unknown"}
for service in ("events", "reminders"):
    assert access[service] in states and doctor[service] == access[service], service

payload("agenda", "--date", "2025-02-29", status=2)
payload("agenda", "--tz", "Invalid/Zone", status=2)
payload("agenda", "--only", "events", "--include-completed", status=2)
payload("auth", "request", "invalid-service", status=2)
payload("doctor", "--unknown-option", status=2)
run("doctor", "--unknown-option", status=2)
assert json.loads(run("doctor", "--input", "-", "--json", stdin='{"fields":"version"}'))["data"] == {"version": version}
for malformed in ('{', '[]', '{"fields":"version","fields":"os"}', '{"fields":"unsupported"}', ' ' * 1048577):
    error = json.loads(run("doctor", "--input", "-", "--json", stdin=malformed, status=2))
    assert error["error"]["code"] == "INVALID_ARGUMENT"
for kind in ("event", "reminder", "calendar", "reminder-list"):
    refusal = json.loads(run(kind, "delete", "--id", "test-only", "--json", status=1))
    assert refusal["error"]["code"] == "CONFIRMATION_REQUIRED"
    if kind in ("calendar", "reminder-list"):
        assert "all items" in refusal["error"]["message"]
print("CLI smoke tests passed.")
PY
