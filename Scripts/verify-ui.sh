#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./Scripts/package.sh --verify-ui
tempBase="${TMPDIR:-/tmp}"
root=$(/usr/bin/mktemp -d "${tempBase%/}/GitAssistant.XXXXXXXX")
printf 'Isolated test folder: %s\n' "$root"
/usr/bin/python3 Scripts/Fixtures.py "$root"
GA_TEST_ROOT="$root" ".build/Verification/Git Assistant QA.app/Contents/MacOS/GitAssistant" 2>&1 | /usr/bin/tee "$root/test.log"
/usr/bin/grep -q '^UI checks passed' "$root/test.log"
printf 'Screenshots: %s/Preview\n' "$root"
