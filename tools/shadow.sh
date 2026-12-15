#!/bin/bash
# Explicit owner entrypoint only. Verification never enters the app loop.
set -euo pipefail
cd "$(dirname "$0")/.."
if (( $# )); then
    printf 'usage: tools/shadow.sh\n' >&2
    exit 64
fi
tools/build.sh release halcyon-shadow
exec .build/release/halcyon-shadow --window
