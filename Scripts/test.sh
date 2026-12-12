#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

developer="$(xcode-select -p)"
frameworks="$developer/Library/Developer/Frameworks"
plugins="$developer/usr/lib/swift/host/plugins/testing"

# Some standalone Command Line Tools omit the Swift Testing search paths.
if [[ "$developer" == */CommandLineTools && -d "$frameworks/Testing.framework" && -d "$plugins" ]]; then
    swift test --disable-xctest \
        -Xswiftc "-F$frameworks" -Xswiftc -plugin-path -Xswiftc "$plugins" \
        -Xlinker -rpath -Xlinker "$frameworks"
else
    swift test
fi

Tests/cli-smoke.sh
python3 -I Tests/skill-contract.py
