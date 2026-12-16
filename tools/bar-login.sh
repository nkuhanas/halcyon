#!/bin/bash
# No install from build, test, status or the dotfiles bootstrap.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# == 1 ]]; then
    case "$1" in
        enable|prepare)
            tools/build.sh release halcyon-bar
            exec /usr/bin/python3 -IB tools/bar_login.py "$1" "$PWD/.build/release/halcyon-bar" ;;
        rollback|status) exec /usr/bin/python3 -IB tools/bar_login.py "$1" ;;
    esac
fi
echo 'Usage: tools/bar-login.sh prepare | enable | status | rollback' >&2
exit 64
