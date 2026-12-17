#!/bin/bash
# Offline by default. No installed preferences, real sessions or Launch Services writes.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
if [[ "$#" == 1 && ( "$1" == --scratch-read || "$1" == --scratch-reveal ) ]]; then
    tools/build.sh release halcyon-files-check
    if [[ "$1" == --scratch-reveal ]]; then
        exec python3 -B tests/files_pty.py --one-reveal
    fi
    exec python3 -B tests/files_pty.py
fi
if (( $# )); then exit 64; fi
export MACOSX_DEPLOYMENT_TARGET=26.0
/usr/bin/python3 -IB tests/files_release.py
for mode in debug release; do
    for name in files files-check workflows-check; do
        tools/build.sh "$mode" "halcyon-$name"
    done
    ".build/$mode/halcyon-files-check"
    ".build/$mode/halcyon-workflows-check"
    python3 -B tests/verify_files.py "$mode"
done
for tool in address thread; do
    directory=".build/qualified-$tool"
    xcrun swift build --disable-automatic-resolution --disable-dependency-cache \
        --scratch-path "$directory" --sanitize "$tool" -c debug \
        -Xswiftc -warnings-as-errors -Xswiftc -strict-concurrency=complete \
        --product halcyon-files-check
    "$directory/debug/halcyon-files-check"
done
python3 -B tests/files_cost.py
git diff --check
echo "PASS · Files, isolated release, parser, palettes, readback and sanitizers. No live request."
