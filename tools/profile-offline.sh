#!/bin/bash
# Optional allocation-count trial, entirely inside temporary test processes.
# Never attach to the desktop, link this meter into a product or time this run.
set -euo pipefail
cd "$(dirname "$0")/.."
if (( $# )); then
    printf 'usage: tools/profile-offline.sh\n' >&2
    exit 64
fi

tools/build.sh release halcyon-desktop-check >&2
tools/build.sh release halcyon-delegation-check >&2
export MACOSX_DEPLOYMENT_TARGET=26.0
work="$(mktemp -d .build/allocations.XXXXXXXX)"
trap 'rm -rf -- "$work"' EXIT
lab=docs/phases/G0.T/lab
xcrun clang -O2 -DCALIBRATE "$lab/Meter.c" -o "$work/calibrate"
HAL_LAB_ALLOCS=1 "$work/calibrate" | python3 -B -c '
import json, sys
clock, malloc = map(json.loads, sys.stdin)
if (clock["allocs"], malloc["traced"], malloc["allocs"], malloc["bytes"]) != (0, 1, 10000, 2560000):
    raise SystemExit("Allocation meter failed calibration")
print("PASS · 10,000 allocations of 256 bytes, zero on clock control", file=sys.stderr)
'
xcrun clang -O2 -c "$lab/Meter.c" -o "$work/meter.o"
# SwiftPM derives the package identity from the checkout directory. Use the
# exact identity and package objects of the tested release configuration.
package="$(python3 -B -c '
import json
commands = json.load(open(".build/release/description.json"))["swiftCommands"]
args, = (cmd["otherArguments"] for cmd in commands.values() if cmd["moduleName"] == "DesktopChecks")
print(args[args.index("-package-name") + 1])
')"
profile_target() {
    local name="$1" directory="$2" target
    local -a objects=()
    shift 2
    for target in "$@"; do
        objects+=(.build/release/"$target".build/*.swift.o)
    done
    xcrun swiftc -O -whole-module-optimization -swift-version 6 -strict-concurrency=complete \
        -warnings-as-errors -package-name "$package" -module-name "$name" -parse-as-library \
        -I .build/release/Modules -D MEASURE_HEAP -import-objc-header "$lab/Lab.h" \
        tests/"$directory"/*.swift "${objects[@]}" "$work/meter.o" -o "$work/$name"
    HAL_LAB_ALLOCS=1 "$work/$name" benchmark
}
profile_target DesktopChecks offline DesktopCore WindowPlanner Delegation PlatformSimulator AppWorkflows OfflineDesktop OfflineMetrics > "$work/rows"
profile_target DelegationChecks delegation DesktopCore Delegation OfflineMetrics >> "$work/rows"
python3 -B -c '
import json, sys
rows = [json.loads(line) for line in sys.stdin]
# The pressure workload intentionally denies one saturated offer on
# each of 100 warmups and 512 sample turns. All other work must fit.
if len({r["case"] for r in rows}) != 51 or len(rows) != 51 or any(
        r["traced"] != 1 or r["n"] != r["ops"] or r["drops"]
        or r["rejects"] != (612 if r["case"].startswith("pressure.") else 0) for r in rows):
    raise SystemExit("Incomplete profile")
for result in rows:
    print(json.dumps({k:result[k] for k in ("case", "ops", "allocs", "bytes", "digest")}, sort_keys=True))
' < "$work/rows"
