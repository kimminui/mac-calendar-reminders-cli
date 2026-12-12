#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
binary="${1:-$root/.build/release/macagenda}"
[[ -x "$binary" ]] || { echo "Pass a built macagenda executable." >&2; exit 1; }
temp="$(mktemp -d "${TMPDIR:-/tmp}/macagenda-test.XXXXXX")"
trap 'rm -rf "$temp"' EXIT
export HOME="$temp/test home"
package="$temp/release"
prefix="$HOME/.local"
bin="$prefix/bin"
journal="$HOME/Library/Application Support/macagenda/sample-receipt"
mkdir -p "$package/Scripts" "$(dirname "$journal")"
printf '%s\n' mock-state > "$journal"
cp "$root/Scripts/"{install,uninstall}.sh "$package/Scripts/"
ditto "$binary" "$package/macagenda"
cd "$package"
shasum -a 256 macagenda > macagenda.sha256

must_fail() {
    if "$@" >/dev/null 2>&1; then
        echo "Expected rejection from $1" >&2
        exit 1
    fi
}

Scripts/install.sh | grep -q '"ok":true'
cmp macagenda "$bin/macagenda"
Scripts/install.sh >/dev/null
Scripts/uninstall.sh --check
Scripts/uninstall.sh
[[ ! -e "$bin/macagenda" && ! -e "$bin/.macagenda.sha256" && "$(cat "$journal")" == mock-state ]]

# Unmanaged files, symlinks and modified managed files must survive.
printf '%s\n' original > "$bin/macagenda"
must_fail Scripts/install.sh
must_fail Scripts/uninstall.sh
[[ "$(cat "$bin/macagenda")" == original ]]
unlink "$bin/macagenda"
ln -s "$journal" "$bin/macagenda"
must_fail Scripts/install.sh
must_fail Scripts/uninstall.sh
[[ "$(cat "$journal")" == mock-state ]]
unlink "$bin/macagenda"
Scripts/install.sh >/dev/null
printf '%s\n' changed > "$bin/macagenda"
must_fail Scripts/install.sh
must_fail Scripts/uninstall.sh
[[ "$(cat "$bin/macagenda")" == changed ]]
printf '%s\n' invalid > macagenda.sha256
must_fail Scripts/install.sh --prefix "$temp/other"

# Test the source checkout layout with a custom prefix.
touch Package.swift
mkdir -p .build/release
mv macagenda .build/release/macagenda
Scripts/install.sh --prefix "$temp/other" >/dev/null
"$temp/other/bin/macagenda" doctor --json | grep -q '"ok":true'
Scripts/uninstall.sh --prefix "$temp/other"
[[ ! -e "$temp/other/bin/macagenda" && "$(cat "$journal")" == mock-state ]]
echo "Install and uninstall smoke checks passed."
