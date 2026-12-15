#!/bin/bash
# Nonproduction clients and provider only. Requires an eligible local GUI login.
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=26.0
for mode in address thread; do
    directory=".build/qualified-$mode"
    xcrun swift build --disable-automatic-resolution --disable-dependency-cache \
        --scratch-path "$directory" --sanitize "$mode" -c debug --product halcyon-check \
        -Xswiftc -warnings-as-errors -Xswiftc -strict-concurrency=complete
    "$directory/debug/halcyon-check" core
    for scenario in sanitized-session finite-worker watchdog-stop watchdog-retry; do
        "$directory/debug/halcyon-check" "$scenario"
    done
done
