#!/bin/bash
# One entry point for installed Halcyon releases. No installation at build time.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "${1:-}" == log ]]; then
    shift
    tool=.build/release/halcyon-activity
    if [[ ! -x "$tool" || Package.swift -nt "$tool" ]] ||
        [[ -n "$(find packages/events packages/activity tools/activity-read apps/activity -name '*.swift' -newer "$tool" -print -quit)" ]]; then
        tools/build.sh release halcyon-activity >&2
    fi
    exec "$tool" "$@"
fi
exec /usr/bin/python3 -IB tools/apps.py "$@"
