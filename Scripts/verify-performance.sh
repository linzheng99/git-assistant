#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
base=$(cd "${TMPDIR:-/tmp}" && pwd -P)
root=$(mktemp -d "$base/GitAssistant-Performance.XXXXXXXX")
trap 'rm -rf -- "$root"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir -p "$root/home" "$root/test"
export HOME="$root/home" XDG_CONFIG_HOME="$root/home/.config" TMPDIR="$root/"
export GA_VERIFY_BUILD="$root/build" GA_VERIFY_PERFORMANCE=1 GA_TEST_ROOT="$root/test"
./Scripts/package.sh --verify-ui

# One fast-import per fixture. Span page and local-day boundaries, including a short final page.
cd "$GA_TEST_ROOT"
/usr/bin/python3 - <<'PY'
import os, pathlib, subprocess
env = dict(HOME=os.environ['HOME'], PATH='/usr/bin:/bin', GIT_CONFIG_NOSYSTEM='1')
for size in (80, 800, 8000, 8081):
    path = str(size)
    def git(*args, data=None):
        subprocess.run(['/usr/bin/git', '-C', path, *args], check=True, input=data, env=env)
    os.mkdir(path)
    git('init', '--quiet', '--template=', '-b', 'main')
    git('config', '--local', 'user.email', 'qa@example.test')
    commits = []
    for i in range(1, size + 1):
        when = 1700000000 + i * 600
        title = f'feat: fixture {size} commit {i}\n'
        commits.append(f'commit refs/heads/main\ncommitter QA <qa@example.test> {when} +0000\ndata {len(title)}\n{title}\n')
    git('fast-import', '--quiet', data=''.join(commits).encode())
pathlib.Path('fixture.json').write_text('{}')
PY
CFFIXED_USER_HOME="$HOME" "$root/build/Verification/Git Assistant QA.app/Contents/MacOS/GitAssistant" 2>&1 | tee "$root/test.log"
grep -q '^Performance checks passed' "$root/test.log"
