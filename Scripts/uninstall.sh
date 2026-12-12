#!/bin/bash
set -euo pipefail

fail() { printf '%s\n' "$*" >&2; exit 1; }

prefix="$HOME/.local"
check=false
while [[ $# -gt 0 ]]; do
    case "$1" in
        --prefix) [[ $# -ge 2 ]] || fail 'Missing --prefix value'
                  prefix="$2"; shift 2 ;;
        --check) check=true; shift ;;
        *) fail 'Usage: Scripts/uninstall.sh [--prefix /absolute/path] [--check]' ;;
    esac
done
[[ "$prefix" == /* && "$prefix" != / ]] || fail 'Choose an absolute installation prefix outside /.'
bin="$prefix/bin"
target="$bin/macagenda"
receipt="$bin/.macagenda.sha256"
[[ ! -L "$prefix" && ! -L "$bin" ]] || fail 'Refusing a symlinked prefix or bin directory.'
for path in "$target" "$receipt"; do
    [[ -f "$path" && ! -L "$path" && -O "$path" ]] || fail 'No matching managed installation. Files left untouched.'
done
actual="$(shasum -a 256 < "$target" | awk '{print $1}')"
[[ "$actual" == "$(cat "$receipt")" ]] || fail 'Installed binary changed. Inspect it manually before proceeding.'
if [[ "$check" == true ]]; then exit 0; fi

unlink "$target"
unlink "$receipt"
printf 'Removed %s. The idempotency journal and macOS permissions are unchanged.\n' "$target"
