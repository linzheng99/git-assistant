#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Only remove the private directory created by this invocation.
base=$(cd "${TMPDIR:-/tmp}" && pwd -P)
root=$(mktemp -d "$base/GitAssistant.XXXXXXXX")
trap 'rm -rf -- "$root"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
export TMPDIR="$root/"

if [[ "${1:-}" == --with-core ]]; then
    swift test --scratch-path "$root/swift-tests" 2>&1 | tee "$root/core.log"
fi

GA_VERIFY_BUILD="$root/build" ./Scripts/package.sh --verify-ui
mkdir "$root/test"
/usr/bin/python3 Scripts/Fixtures.py "$root/test"
GA_TEST_ROOT="$root/test" "$root/build/Verification/Git Assistant QA.app/Contents/MacOS/GitAssistant" 2>&1 | tee "$root/test.log"
grep -q '^UI checks passed' "$root/test.log"
if [[ "${KEEP_REPORT:-0}" == 1 ]]; then
    report=$(mktemp -d "$base/GitAssistant-report.XXXXXXXX")
    mv "$root/test/Preview" "$root/test.log" "$report/"
    if [[ -f "$root/core.log" ]]; then mv "$root/core.log" "$report/"; fi
    printf 'Report: %s\n' "$report"
fi
