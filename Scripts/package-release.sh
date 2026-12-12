#!/bin/bash
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 || ! "$1" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo 'Usage: Scripts/package-release.sh v1.0.0 [output-directory]' >&2
    exit 2
fi
tag="$1"
root="$(cd "$(dirname "$0")/.." && pwd)"
out="${2:-$root/.build/release-assets}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
stage="$(mktemp -d "$out/.staging.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
name="macagenda-$tag-macos-universal"
package="$stage/$name"

cd "$root"
export MACOSX_DEPLOYMENT_TARGET=14.0
args=(-c release --product macagenda
      --arch arm64 --arch x86_64 -debug-info-format none)
swift build "${args[@]}"
products="$(swift build "${args[@]}" --show-bin-path)"
mkdir -p "$package"/{Scripts,docs,skills/apple-agenda/references}
ditto "$products/macagenda" "$package/macagenda"
archs="$(lipo -archs "$package/macagenda")"
for arch in arm64 x86_64; do
    [[ " $archs " == *" $arch "* ]] || { echo "Missing $arch slice." >&2; exit 1; }
done
echo "Verified architectures: $archs"

if [[ -n "${MACAGENDA_SIGN_IDENTITY:-}" ]]; then
    codesign --force --timestamp --options runtime --sign "$MACAGENDA_SIGN_IDENTITY" "$package/macagenda"
else
    # Ad hoc integrity for both slices, without a publisher identity.
    codesign --force --sign - "$package/macagenda"
fi
codesign --verify --strict --all-architectures "$package/macagenda"
[[ "$("$package/macagenda" --version)" == "${tag#v}" ]] || {
    echo 'Version mismatch between the binary and tag.' >&2
    exit 1
}
Tests/cli-smoke.sh "$package/macagenda"
python3 -I Tests/skill-contract.py "$package/macagenda"
cp LICENSE README.md README.ko.md CONTRIBUTING.md CHANGELOG.md "$package/"
cp Scripts/{install,uninstall}.sh "$package/Scripts/"
# Explicit list keeps local notes and other untracked files out of the archive.
cp docs/{ARCHITECTURE,CLI_SPEC,CAPABILITIES,SECURITY,AGENT_INTEGRATION,RELEASE}.md "$package/docs/"
cp skills/apple-agenda/SKILL.md "$package/skills/apple-agenda/"
cp skills/apple-agenda/references/{commands,workflows,error-codes,capabilities}.md "$package/skills/apple-agenda/references/"

(cd "$package" && shasum -a 256 macagenda > macagenda.sha256 && shasum -a 256 -c macagenda.sha256)
cd "$stage"
ditto -c -k --norsrc --keepParent "$name" "$name.zip"
shasum -a 256 "$name.zip" > SHA256SUMS
shasum -a 256 -c SHA256SUMS
mv -f "$name.zip" SHA256SUMS "$out/"
printf 'Release files in %s\n' "$out"
