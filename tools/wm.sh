#!/bin/bash
# Explicit foreground commands. No installer, login hook or background job.
set -euo pipefail
cd "$(dirname "$0")/.."
wm=.build/release/halcyon-wm
case "${1:-}" in
    restore|status)
        if [[ ! -x "$wm" ]]; then
            echo "No local WM build. If a trial died, confirm it has stopped, then run /opt/homebrew/bin/aerospace enable on." >&2
            exit 1
        fi
        ;;
    check|rehearse|baseline|trial|prove)
        tools/build.sh release halcyon-wm >&2
        if [[ "$1" == prove ]]; then
            tools/build.sh release halcyon-wm-stage >&2
        fi
        ;;
    *)
        echo "usage: tools/wm.sh check | rehearse | status | baseline SECONDS | prove | trial SECONDS | restore" >&2
        exit 64
        ;;
esac
exec "$wm" "$@"
