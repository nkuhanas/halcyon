#!/bin/bash
# Never start a live panel or talk to a running application. Only the
# qualification binary receives the private child-process fixture argument.
set -euo pipefail
cd "$(dirname "$0")/.."
if (( $# )); then
    echo 'Usage: tools/verify-bar.sh' >&2
    exit 64
fi
umask 077
scratch="$(mktemp -d "${TMPDIR:-/tmp}/halcyon-check-rail.XXXXXXXX")"
trap 'rm -r -- "$scratch"' EXIT
tools/verify-meters.sh
for mode in debug release; do
    tools/build.sh "$mode" halcyon-bar
    tools/build.sh "$mode" halcyon-bar-check
    bin=".build/$mode"
    codesign --verify --strict "$bin/halcyon-bar"
    "$bin/halcyon-bar-check"
    "$bin/halcyon-bar-check" --render "$scratch/$mode"
done
diff -rq "$scratch/debug" "$scratch/release"

export MACOSX_DEPLOYMENT_TARGET=26.0
for mode in address thread; do
    directory=".build/qualified-$mode"
    xcrun swift build --disable-automatic-resolution --disable-dependency-cache \
        --scratch-path "$directory" --sanitize "$mode" -c debug \
        -Xswiftc -warnings-as-errors -Xswiftc -strict-concurrency=complete \
        --product halcyon-bar-check
    "$directory/debug/halcyon-bar-check"
done

symbols="$(xcrun nm .build/release/halcyon-bar)"
if grep -Eq 'BarChecks|MeterChecks|WindowPlanner|NativeObservation|AeroSpaceReader|DelegationBroker|_socket$|_listen$|_bind$|_AXUIElement|_CGEvent|_SCStream|_SCScreenshot|_CGWindowListCreateImage|_CGDisplayCreateImage|_IOPMAssertion|_CGConfigureDisplay' <<<"$symbols"; then
    echo 'Unexpected status bar dependency' >&2
    exit 1
fi
for symbol in '_OBJC_CLASS_$_NSPanel' _CGWindowListCopyWindowInfo _socketpair \
              _SCDynamicStoreSetNotificationKeys _AudioObjectGetPropertyData _IOPSCopyPowerSourcesInfo \
              _IORegistryEntryCreateCFProperty _host_statistics _statfs; do
    grep -Fq " $symbol" <<<"$symbols" || { echo "Missing $symbol" >&2; exit 1; }
done
python3 -B tests/verify_bar.py
git diff --check
echo 'PASS · native bar, rollback and process fixtures, sanitizer runs and render parity. No live switch.'
