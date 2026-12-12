#!/bin/bash
set -euo pipefail

fail() { printf '%s\n' "$*" >&2; exit 1; }

root="$(cd "$(dirname "$0")/.." && pwd)"
prefix="$HOME/.local"
if [[ $# -eq 2 && "$1" == --prefix ]]; then
    prefix="$2"
elif [[ $# -ne 0 ]]; then
    fail 'Usage: Scripts/install.sh [--prefix /absolute/path]'
fi
[[ "$prefix" == /* && "$prefix" != / ]] || fail 'Choose an absolute installation prefix outside /.'
bin="$prefix/bin"
[[ ! -L "$prefix" && ! -L "$bin" ]] || fail 'Refusing a symlinked prefix or bin directory.'

if [[ -f "$root/Package.swift" ]]; then
    source_binary="$root/.build/release/macagenda"
    [[ -x "$source_binary" ]] || fail 'Run swift build -c release from the checkout before installing.'
else
    source_binary="$root/macagenda"
    [[ -f "$root/macagenda.sha256" ]] || fail 'Missing release checksum.'
    (cd "$root" && shasum -a 256 macagenda | cmp -s - macagenda.sha256) ||
        fail 'Release binary checksum mismatch.'
fi

[[ -f "$source_binary" && ! -L "$source_binary" ]] || fail 'Expected a regular macagenda binary.'
mkdir -p "$bin"
target="$bin/macagenda"
receipt="$bin/.macagenda.sha256"
if [[ -e "$target" || -L "$target" || -e "$receipt" || -L "$receipt" ]]; then
    "$root/Scripts/uninstall.sh" --check --prefix "$prefix"
fi

stage="$(mktemp -d "$bin/.macagenda-install.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
ditto "$source_binary" "$stage/macagenda"
chmod 755 "$stage/macagenda"
"$stage/macagenda" --version >/dev/null
shasum -a 256 < "$stage/macagenda" | awk '{print $1}' > "$stage/receipt"
mv -f "$stage/macagenda" "$target"
mv -f "$stage/receipt" "$receipt"
printf 'Installed %s. Add %s to PATH or use the full path.\n' "$target" "$bin" >&2
"$target" doctor --json
