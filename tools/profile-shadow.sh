#!/bin/bash
# Attribute the private 10 Hz replay tail without adding probes to the
# shipping app or changing the historical --paced measurement path.
set -euo pipefail
cd "$(dirname "$0")/.."
if (( $# > 1 )) || [[ $# == 1 && "$1" != check ]]; then
    printf 'usage: tools/profile-shadow.sh [check]\n' >&2
    exit 64
fi

tools/build.sh release halcyon-preview >&2
export MACOSX_DEPLOYMENT_TARGET=26.0
work="$(mktemp -d .build/frame-profile.XXXXXXXX)"
trap 'rm -rf -- "$work"' EXIT
# Use SwiftPM's package identity even when the checkout directory is renamed.
package="$(python3 -B -c '
import json
description = json.load(open(".build/release/description.json"))
args, = (c["otherArguments"] for c in description["swiftCommands"].values()
         if c["moduleName"] == "DesktopPreview")
print(args[args.index("-package-name") + 1])
')"
objects=()
for target in DesktopCore WindowPlanner WindowInventory ShadowPlanning Delegation PlatformSimulator \
              AppWorkflows OfflineDesktop HalcyonAppearance DesktopPresentation; do
    objects+=(.build/release/"$target".build/*.swift.o)
done
xcrun swiftc -O -whole-module-optimization -swift-version 6 -strict-concurrency=complete \
    -warnings-as-errors -package-name "$package" -module-name FrameCosts -parse-as-library \
    -I .build/release/Modules apps/preview/Headless.swift tests/bench/FrameCosts.swift \
    "${objects[@]}" -o "$work/frames"
"$work/frames" "$@"
