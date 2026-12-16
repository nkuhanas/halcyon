#!/bin/bash
# Explicit, current-login visual handoff. A build by itself never switches bars.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
    start|status|stop) ;;
    *) echo 'Usage: tools/bar.sh start [1..1440 minutes] | status [--json] | stop' >&2; exit 64 ;;
esac
binary=".build/release/halcyon-bar"
if [[ "$1" == start || ! -x "$binary" ]]; then
    build_log="$(tools/build.sh release halcyon-bar 2>&1)" || {
        printf '%s\n' "$build_log" >&2
        exit 1
    }
fi
exec "$binary" "$@"
