#!/bin/bash
# Fixture-only checks for the meter readers and the bounded child transport.
set -euo pipefail
cd "$(dirname "$0")/.."
if (( $# )); then
    echo 'Usage: tools/verify-meters.sh' >&2
    exit 64
fi

for mode in debug release; do
    tools/build.sh "$mode" halcyon-meters-check
    ".build/$mode/halcyon-meters-check"
done

export MACOSX_DEPLOYMENT_TARGET=26.0
# The independent per-core comparison requires explicit opt-in. Compile only.
xcrun swiftc -O -swift-version 6 -strict-concurrency=complete -warnings-as-errors \
    -package-name MeterCrossCheck tests/bench/MeterCPU.swift integrations/meters/Sensors.swift \
    -o .build/check-meter-cpu
for mode in address thread; do
    directory=".build/qualified-$mode"
    xcrun swift build --disable-automatic-resolution --disable-dependency-cache \
        --scratch-path "$directory" --sanitize "$mode" -c debug \
        -Xswiftc -warnings-as-errors -Xswiftc -strict-concurrency=complete \
        --product halcyon-meters-check
    "$directory/debug/halcyon-meters-check"
done

git diff --check
echo 'PASS · meter fixtures, child transport and sanitizers.'
