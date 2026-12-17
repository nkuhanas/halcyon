#!/bin/bash
# No live holds, general pasteboard access, desktop, signed endpoints or login effects.
set -euo pipefail
cd "$(dirname "$0")/.."
if (( $# )); then exit 64; fi
umask 077
export MACOSX_DEPLOYMENT_TARGET=26.0
for mode in debug release; do
    tools/build.sh "$mode"
    ".build/$mode/halcyon-services-check"
    test "$(printf '/tmp/a\0/tmp/b\0' | ".build/$mode/halcyon-services-check" --private-files)" = 2
    # Require a handled refusal for an incomplete stream, not a crash.
    outcome=0
    printf '/tmp/a\0/tmp/b' | ".build/$mode/halcyon-services-check" --private-files 2>/dev/null || outcome=$?
    test "$outcome" = 1
    /usr/bin/python3 -IB tests/desktop_profiles.py "$mode" Profiles.test_system_profile Profiles.test_no_code_from_profile
    /usr/bin/python3 -IB tests/verify_services.py "$mode"
done
.build/release/halcyon-services-check benchmark
for mode in address thread; do
    directory=".build/qualified-$mode"
    xcrun swift build --disable-automatic-resolution --disable-dependency-cache \
        --scratch-path "$directory" --sanitize "$mode" -c debug \
        -Xswiftc -warnings-as-errors -Xswiftc -strict-concurrency=complete \
        --product halcyon-services-check
    "$directory/debug/halcyon-services-check"
done
/usr/bin/python3 -B tests/services_cost.py
git diff --check
echo 'PASS · Power, Clipboard and System, offline only'
