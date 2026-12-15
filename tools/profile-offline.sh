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
objects=()
for target in DesktopCore WindowPlanner Delegation PlatformSimulator OfflineDesktop OfflineMetrics; do
    objects+=(.build/release/"$target".build/*.swift.o)
done
xcrun swiftc -O -whole-module-optimization -swift-version 6 -strict-concurrency=complete \
    -warnings-as-errors -package-name "$package" -module-name DesktopChecks -parse-as-library \
    -I .build/release/Modules -D MEASURE_HEAP -import-objc-header "$lab/Lab.h" \
    tests/offline/*.swift "${objects[@]}" "$work/meter.o" -o "$work/sample"
HAL_LAB_ALLOCS=1 "$work/sample" benchmark | python3 -B -c '
import json, sys
rows = [json.loads(line) for line in sys.stdin]
if len({r["case"] for r in rows}) != 48 or len(rows) != 48 or any(
        r["traced"] != 1 or r["n"] != r["ops"] or r["drops"] or r["rejects"] for r in rows):
    raise SystemExit("Incomplete profile")
for result in rows:
    print(json.dumps({k:result[k] for k in ("case", "ops", "allocs", "bytes", "digest")}, sort_keys=True))
'
