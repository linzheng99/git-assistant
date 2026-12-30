#!/bin/bash
set -euo pipefail
exec "$(dirname "$0")/verify-ui.sh" --with-core
