#!/bin/bash
# No installed profiles, device inventory, settings writes, visible apps, or event posting.
set -euo pipefail
cd "$(dirname "$0")/.."
if (( $# )); then exit 64; fi
umask 077
scratch="$(mktemp -d "${TMPDIR:-/tmp}/halcyon-input.XXXXXXXX")"
trap 'rm -r -- "$scratch"' EXIT
export MACOSX_DEPLOYMENT_TARGET=26.0
/usr/bin/python3 -IB tests/input_release.py
for mode in debug release; do
    for product in input settings profile input-check; do
        tools/build.sh "$mode" "halcyon-$product"
    done
    bin=".build/$mode"
    "$bin/halcyon-input" --help
    "$bin/halcyon-settings" --help
    "$bin/halcyon-input-check"
    mkdir "$scratch/$mode"
    "$bin/halcyon-input-check" render "$scratch/$mode"
    /usr/bin/python3 -IB tests/desktop_profiles.py "$mode"
    /usr/bin/python3 -IB tests/verify_input.py "$mode"
done
diff -rq "$scratch/debug" "$scratch/release"
.build/release/halcyon-input-check benchmark
for mode in address thread; do
    directory=".build/qualified-$mode"
    xcrun swift build --disable-automatic-resolution --disable-dependency-cache \
        --scratch-path "$directory" --sanitize "$mode" -c debug \
        -Xswiftc -warnings-as-errors -Xswiftc -strict-concurrency=complete \
        --product halcyon-input-check
    "$directory/debug/halcyon-input-check"
done
git diff --check
echo "PASS · device routing and Settings checks. No real input or login changes."
