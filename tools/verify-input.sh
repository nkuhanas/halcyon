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
/usr/bin/python3 -IB tests/keyboard_migration.py
for mode in debug release; do
    for product in input settings profile input-check keyboard-check; do
        tools/build.sh "$mode" "halcyon-$product"
    done
    bin=".build/$mode"
    "$bin/halcyon-input" --help
    "$bin/halcyon-settings" --help
    "$bin/halcyon-input-check"
    "$bin/halcyon-keyboard-check"
    mkdir "$scratch/$mode"
    "$bin/halcyon-input-check" render "$scratch/$mode"
    # The full profile suite also checks the WM and bar executables in verify-wm.sh.
    /usr/bin/python3 -IB tests/desktop_profiles.py "$mode" \
        Profiles.test_pointer_profile_contract Profiles.test_publication_fence \
        Profiles.test_tamper Profiles.test_only_checked_properties Profiles.test_no_code_from_profile
    /usr/bin/python3 -IB tests/verify_input.py "$mode"
done
diff -rq "$scratch/debug" "$scratch/release"
.build/release/halcyon-input-check benchmark
.build/release/halcyon-keyboard-check benchmark
for mode in address thread; do
    directory=".build/qualified-$mode"
    for product in halcyon-input-check halcyon-keyboard-check; do
        xcrun swift build --disable-automatic-resolution --disable-dependency-cache \
        --scratch-path "$directory" --sanitize "$mode" -c debug \
        -Xswiftc -warnings-as-errors -Xswiftc -strict-concurrency=complete \
        --product "$product"
        "$directory/debug/$product"
    done
done
python3 -B tests/input_cost.py
python3 -B tests/keyboard_cost.py
git diff --check
echo "PASS · device routing and Settings checks. No real input or login changes."
