#!/bin/bash
# Only start and stop hand off existing items. No installation or relinking.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
    start|sample|status|stop) ;;
    *) echo 'Usage: tools/meters.sh sample [--json] | status [--json] | start [1..240 minutes] | stop' >&2; exit 64 ;;
esac
binary=".build/release/halcyon-meters"
if [[ "$1" == start || "$1" == sample || ! -x "$binary" ]]; then
    build_log="$(tools/build.sh release halcyon-meters 2>&1)" || {
        printf '%s\n' "$build_log" >&2
        exit 1
    }
fi
exec "$binary" "$@"
