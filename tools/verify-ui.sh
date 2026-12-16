#!/bin/bash
# Isolated AppKit components, no visible windows, desktop observations or login services.
set -euo pipefail
cd "$(dirname "$0")/.."
if (( $# )); then exit 64; fi
umask 077
export MACOSX_DEPLOYMENT_TARGET=26.0
for mode in debug release; do
    tools/build.sh "$mode" halcyon-ui-check
    ".build/$mode/halcyon-ui-check"
done
for mode in address thread; do
    directory=".build/qualified-$mode"
    xcrun swift build --disable-automatic-resolution --disable-dependency-cache \
        --scratch-path "$directory" --sanitize "$mode" -c debug \
        -Xswiftc -warnings-as-errors -Xswiftc -strict-concurrency=complete \
        --product halcyon-ui-check
    "$directory/debug/halcyon-ui-check"
done
git diff --check
echo "PASS · UI lifetime, presentation and surface roles"
