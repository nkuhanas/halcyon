#!/bin/bash
# Explicit foreground commands. No installer, login hook or background job.
set -euo pipefail
cd "$(dirname "$0")/.."
wm=.build/release/halcyon-wm
build_product() {
    local log
    if ! log="$(tools/build.sh release "$1" 2>&1)"; then
        printf '%s\n' "$log" >&2
        exit 1
    fi
}
case "${1:-}" in
    restore|status)
        if [[ ! -x "$wm" ]]; then
            echo "No local WM build. If a trial died, confirm it has stopped, then run /opt/homebrew/bin/aerospace enable on." >&2
            exit 1
        fi
        ;;
    check|rehearse|baseline|trial|prove)
        echo "Checking release build…" >&2
        build_product halcyon-wm
        if [[ "$1" == prove ]]; then
            build_product halcyon-wm-stage
        fi
        ;;
    *)
        echo "usage: tools/wm.sh check | rehearse | status | baseline SECONDS | prove | trial SECONDS [--stats] | restore" >&2
        exit 64
        ;;
esac
exec "$wm" "$@"
