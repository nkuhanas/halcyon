#!/bin/bash
# Builds and status checks never take over the desktop. Installation and
# startup are separate, explicit commands.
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
    prepare)
        shift
        [[ $# == 0 || ( $# == 1 && $1 == --local-signing ) ]] || exit 64
        build_product halcyon-wm
        exec /usr/bin/python3 -IB tools/wm_login.py prepare "$PWD/$wm" "$@"
        ;;
    login-check|enable|rollback|login-status)
        (( $# == 1 )) || exit 64
        exec /usr/bin/python3 -IB tools/wm_login.py "$1"
        ;;
    restore|status)
        installed="$HOME/Applications/Halcyon WM.app/Contents/MacOS/halcyon-wm"
        if [[ -x "$installed" && -f "$HOME/Library/LaunchAgents/io.halcyon.wm.plist" ]]; then
            wm="$installed"
        fi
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
        echo "usage: tools/wm.sh check | rehearse | status | baseline SECONDS | prove | trial SECONDS [--stats] | restore | prepare [--local-signing] | login-check | enable | rollback | login-status" >&2
        exit 64
        ;;
esac
exec "$wm" "$@"
