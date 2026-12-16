#!/bin/bash
# Isolated storage and synthetic crash headers only. No real reports or desktop changes.
set -euo pipefail
cd "$(dirname "$0")/.."
if (( $# )); then exit 64; fi
umask 077
for mode in debug release; do
    tools/build.sh "$mode" halcyon-activity
    tools/build.sh "$mode" halcyon-activity-check
    bin=".build/$mode"
    "$bin/halcyon-activity" --help >/dev/null
    "$bin/halcyon-activity-check"
    codesign --verify --strict "$bin/halcyon-activity"
done
export MACOSX_DEPLOYMENT_TARGET=26.0
for mode in address thread; do
    directory=".build/qualified-$mode"
    xcrun swift build --disable-automatic-resolution --disable-dependency-cache \
        --scratch-path "$directory" --sanitize "$mode" -c debug \
        -Xswiftc -warnings-as-errors -Xswiftc -strict-concurrency=complete \
        --product halcyon-activity-check
    "$directory/debug/halcyon-activity-check"
done
python3 -B tests/verify_activity.py
bash -n tools/apps.sh
git diff --check
echo "PASS · activity timing, retention, failure isolation and production boundaries"
