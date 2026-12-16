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
    prepare|update)
        command="$1"
        shift
        [[ $# == 0 || ( $command == prepare && $# == 1 && $1 == --local-signing ) ]] || exit 64
        build_product halcyon-wm
        exec /usr/bin/python3 -IB tools/wm_login.py "$command" "$PWD/$wm" "$@"
        ;;
    login-check|enable|relaunch|login-status)
        (( $# == 1 )) || exit 64
        exec /usr/bin/python3 -IB tools/wm_login.py "$1"
        ;;
    status)
        installed="$HOME/Applications/Halcyon WM.app/Contents/MacOS/halcyon-wm"
        if [[ -x "$installed" && -f "$HOME/Library/LaunchAgents/io.halcyon.wm.plist" ]]; then
            wm="$installed"
        fi
        if [[ ! -x "$wm" ]]; then
            echo "No installed or locally built Halcyon WM. Run tools/wm.sh prepare." >&2
            exit 1
        fi
        ;;
    check|rehearse|baseline)
        echo "Checking release build…" >&2
        build_product halcyon-wm
        ;;
    *)
        echo "usage: tools/wm.sh check | rehearse | status | baseline SECONDS | prepare [--local-signing] | login-check | enable | relaunch | update | login-status" >&2
        exit 64
        ;;
esac
exec "$wm" "$@"
