#!/bin/bash
# One entry point for installed Halcyon releases. No installation at build time.
set -euo pipefail
caller="$PWD"
cd "$(dirname "$0")/.."
# Command-line tools run from a fresh release build, in the caller's folder.
case "${1:-}" in
    log)
        shift
        product=halcyon-activity
        sources=(packages/events packages/activity tools/activity-read apps/activity)
        ;;
    scope | context)
        product=halcyon
        sources=(packages/scopes apps/cli)
        ;;
    *) exec /usr/bin/python3 -IB tools/apps.py "$@" ;;
esac
tool="$PWD/.build/release/$product"
if [[ ! -x "$tool" || Package.swift -nt "$tool" ]] ||
    [[ -n "$(find "${sources[@]}" -name '*.swift' -newer "$tool" -print -quit)" ]]; then
    tools/build.sh release "$product" >&2
fi
cd "$caller"
exec "$tool" "$@"
