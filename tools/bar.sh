#!/bin/bash
# Prefer the installed, hash-checked release. Never install or change startup here.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
    start|status|stop) ;;
    *) echo 'Usage: tools/bar.sh start [1..1440 minutes] | status [--json] | stop' >&2; exit 64 ;;
esac
if [[ -f "$HOME/Library/LaunchAgents/io.halcyon.bar.plist" ]]; then
    exec /usr/bin/python3 -IB tools/bar_login.py control "$@"
fi
if [[ "$1" == start ]] && /usr/bin/pgrep -x -U "$UID" sketchybar >/dev/null; then
    echo 'Another bar is still active. Use tools/bar-login.sh enable for the reversible switch.' >&2
    exit 1
fi
binary=".build/release/halcyon-bar"
if [[ "$1" == start || ! -x "$binary" ]]; then
    build_log="$(tools/build.sh release halcyon-bar 2>&1)" || {
        printf '%s\n' "$build_log" >&2
        exit 1
    }
fi
exec "$binary" "$@"
