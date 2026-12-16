#!/bin/bash
# No NSApplication event loop, live keyboard registration, vendor CLI, AX
# query, foreground app launch or desktop action in automated checks.
set -euo pipefail
cd "$(dirname "$0")/.."
if (( $# )); then exit 64; fi
bash -n tools/wm.sh
bash -n tools/profile-desktop.sh
status=0
tools/profile-desktop.sh >/dev/null 2>&1 || status=$?
test "$status" = 64
/usr/bin/python3 -IB tests/wm_login.py
export MACOSX_DEPLOYMENT_TARGET=26.0
for mode in debug release; do
    tools/build.sh "$mode"
    ".build/$mode/halcyon-wm-check"
    python3 -B tests/verify_wm.py "$mode"
    /usr/bin/python3 -IB tests/desktop_profiles.py "$mode"
done
python3 -B tests/wm_cutover.py
python3 -B tests/wm_performance.py --measure
python3 -B tests/wm_interactive.py
python3 -B tests/wm_resident.py --measure
for mode in address thread; do
    directory=".build/qualified-$mode"
    xcrun swift build --disable-automatic-resolution --disable-dependency-cache \
        --scratch-path "$directory" --sanitize "$mode" -c debug \
        -Xswiftc -warnings-as-errors -Xswiftc -strict-concurrency=complete \
        --product halcyon-wm-check
    "$directory/debug/halcyon-wm-check"
done
git diff --check
echo "PASS · WM transaction, failure containment and native relaunch gates. No handoff attempted."
