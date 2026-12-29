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
# The two earlier designs are immutable qualification records. Keep checking
# their original bytes separately from today's rendered output.
references="$PWD/docs/design/rooftops"
shasum -a 256 -c "$references/historical.sha256"
tools/verify-meters.sh
/bin/bash -n tools/bar.sh
/bin/bash -n tools/bar-login.sh
/bin/bash -n tools/profile-bar.sh
status=0
tools/profile-bar.sh >/dev/null 2>&1 || status=$?
test "$status" = 64
python3 -B tests/bar_performance.py
/usr/bin/python3 -IB tests/bar_login.py
/bin/bash -n tools/apps.sh
/usr/bin/python3 -IB tests/personal_release.py
for mode in debug release; do
    tools/build.sh "$mode" halcyon-bar
    tools/build.sh "$mode" halcyon-bar-check
    bin=".build/$mode"
    tools/build.sh "$mode" halcyon-launcher-check
    "$bin/halcyon-launcher-check"
    codesign --verify --strict "$bin/halcyon-bar"
    "$bin/halcyon-bar-check"
    "$bin/halcyon-bar-check" --theme-sync
    for theme in poimandres-storm ivory catppuccin-mocha; do
        test "$("$bin/halcyon-bar-check" --read-theme -theme "$theme")" = "$theme"
    done
    test "$("$bin/halcyon-bar-check" --read-theme -theme retired)" = poimandres-storm
    "$bin/halcyon-bar-check" --render "$scratch/$mode"
    "$bin/halcyon-bar-check" --memory-images "$scratch/$mode"
    # macOS draws these four panels for the displays that are connected, so each kind has its references.
    panels='(themes|memory|confirm|activity-menu)\.png$'
    if [[ "$(sips -g pixelWidth "$scratch/$mode/memory.png" | awk 'END { print $2 }')" == 446 ]]; then
        { grep -vE "$panels" "$references/bar.sha256"; cat "$references/bar-1x.sha256"; } > "$scratch/references"
    else
        cp "$references/bar.sha256" "$scratch/references"
    fi
    (cd "$scratch/$mode" && shasum -a 256 -c "$scratch/references")
    for f in themes power clip memory confirm built-in external activity-menu launcher; do
        for theme in ivory catppuccin-mocha; do
            if cmp -s "$scratch/$mode/$f.png" "$scratch/$mode/$theme/$f.png"; then exit 1; fi
        done
        if cmp -s "$scratch/$mode/ivory/$f.png" "$scratch/$mode/catppuccin-mocha/$f.png"; then exit 1; fi
    done
    if cmp -s "$scratch/$mode/memory.png" "$scratch/$mode/confirm.png"; then exit 1; fi
done
diff -rq "$scratch/debug" "$scratch/release"
.build/release/halcyon-bar-check --memory-workload

export MACOSX_DEPLOYMENT_TARGET=26.0
# The separate sampler requires an explicit live session. Compile and
# exercise only the rejection path for a duplicated process identifier.
xcrun swiftc -O -swift-version 6 -strict-concurrency=complete -warnings-as-errors \
    tests/bench/BarCost.swift -o .build/check-bar-cost
status=0
.build/check-bar-cost --live "$$" "$$" || status=$?
test "$status" = 64
for mode in address thread; do
    directory=".build/qualified-$mode"
    xcrun swift build --disable-automatic-resolution --disable-dependency-cache \
        --scratch-path "$directory" --sanitize "$mode" -c debug \
        -Xswiftc -warnings-as-errors -Xswiftc -strict-concurrency=complete \
        --product halcyon-bar-check
    "$directory/debug/halcyon-bar-check"
done

symbols="$(xcrun nm .build/release/halcyon-bar)"
if grep -Eq 'SketchyBar|BarChecks|MeterChecks|WindowPlanner|NativeObservation|DelegationBroker|_AXUIElement|_CGEvent|_SCStream|_SCScreenshot|_CGWindowListCreateImage|_CGDisplayCreateImage|_task_for_pid|_proc_terminate|_IOPMAssertionDeclare|_IOPMAssertionSet|_CGConfigureDisplay' <<<"$symbols"; then
    echo 'Unexpected status bar dependency' >&2
    exit 1
fi
for symbol in '_OBJC_CLASS_$_NSPanel' _CGWindowListCopyWindowInfo _socketpair _socket _connect _SecCodeCheckValidity \
              _listen _bind _IOPMAssertionCreateWithDescription _IOPMAssertionRelease _IOPMAssertionCopyProperties \
              _SCDynamicStoreSetNotificationKeys _AudioObjectGetPropertyData _IOPSCopyPowerSourcesInfo \
              _IORegistryEntryCreateCFProperty _host_statistics _statfs \
              _proc_signal_with_audittoken _proc_pidpath_audittoken _task_name_for_pid; do
    grep -Fq " $symbol" <<<"$symbols" || { echo "Missing $symbol" >&2; exit 1; }
done
python3 -B tests/verify_bar.py
git diff --check
echo 'PASS · native bar, native upgrades and process fixtures, sanitizer runs and render parity. No live switch.'
