#!/bin/bash
# Fixture-only checks. Never run a real sample, launch the bar, or query it.
set -euo pipefail
cd "$(dirname "$0")/.."
if (( $# )); then
    echo 'Usage: tools/verify-meters.sh' >&2
    exit 64
fi

for mode in debug release; do
    tools/build.sh "$mode" halcyon-meters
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

binary=".build/release/halcyon-meters"
codesign --verify --strict "$binary"
symbols="$(xcrun nm "$binary")"
if grep -Eq 'AeroSpaceReader|NativeObservation|WindowPlanner|MeterChecks|_socket$|_CGWindow|_CGEvent|_AXUIElement|_NSWorkspace|_SCStream' <<<"$symbols"; then
    echo 'Unexpected meter dependency' >&2
    exit 1
fi
for symbol in _IOPSCopyPowerSourcesInfo _host_statistics _sysctlbyname _statfs _posix_spawn; do
    grep -Fq " $symbol" <<<"$symbols" || { echo "Missing $symbol" >&2; exit 1; }
done
git diff --check
echo 'PASS · meter fixtures, sanitizers, local signature and dependency checks. No live handoff.'
