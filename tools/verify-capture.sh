#!/bin/bash
# Private media, isolated locks and a private pasteboard. Never run a capture mode.
set -euo pipefail
cd "$(dirname "$0")/.."
if (( $# )); then exit 64; fi
umask 077
scratch="$(mktemp -d "${TMPDIR:-/tmp}/halcyon-media.XXXXXXXX")"
trap 'rm -r -- "$scratch"' EXIT
/usr/bin/python3 -IB tests/capture_release.py
/usr/bin/python3 -IB tests/personal_release.py
for mode in debug release; do
    tools/build.sh "$mode" halcyon-capture
    tools/build.sh "$mode" halcyon-capture-check
    bin=".build/$mode"
    codesign --verify --strict "$bin/halcyon-capture"
    mkdir "$scratch/$mode"
    "$bin/halcyon-capture-check" verify "$scratch/$mode"
    python3 -B tests/verify_capture.py "$bin" "$scratch/$mode"
done
for item in storm.png ivory.png mocha.png chart.png mode-{poimandres-storm,ivory,catppuccin-mocha}-{0,1,2,3}.png; do
    cmp "$scratch/debug/$item" "$scratch/release/$item"
done
export MACOSX_DEPLOYMENT_TARGET=26.0
for mode in address thread; do
    directory=".build/qualified-$mode"
    xcrun swift build --disable-automatic-resolution --disable-dependency-cache \
        --scratch-path "$directory" --sanitize "$mode" -c debug \
        -Xswiftc -warnings-as-errors -Xswiftc -strict-concurrency=complete \
        --product halcyon-capture-check
    "$directory/debug/halcyon-capture-check"
done
git diff --check
echo "PASS · offline capture, no screen access or general clipboard"
