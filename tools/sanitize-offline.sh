#!/bin/bash
# Run the in-memory suites under both sanitizers. Never run the graphical app loop.
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=26.0
for mode in address thread; do
    printf '\n== Offline checks with %s sanitizer ==\n' "$mode"
    directory=".build/qualified-$mode"
    xcrun swift build --disable-automatic-resolution --disable-dependency-cache \
        --scratch-path "$directory" --sanitize "$mode" -c debug \
        -Xswiftc -warnings-as-errors -Xswiftc -strict-concurrency=complete
    folder="$directory/debug"
    "$folder/halcyon-plan-fixtures" tests/fixtures/planner
    "$folder/halcyon-delegation-check"
    "$folder/halcyon-simulator-check"
    "$folder/halcyon-desktop-check"
    "$folder/halcyon-preview" --verify
done
