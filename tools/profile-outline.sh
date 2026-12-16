#!/bin/bash
# Renderer microcosts or an explicit WindowServer check with two isolated
# processes. No interface for choosing a target from the owner's desktop.
set -euo pipefail
cd "$(dirname "$0")/.."
if (( $# != 1 )) || [[ "$1" != --draw && "$1" != --check-order ]]; then
    echo 'usage: tools/profile-outline.sh --draw | --check-order' >&2
    exit 64
fi
umask 077
tools/build.sh release halcyon-ui-check >&2
work="$(mktemp -d .build/outline.XXXXXXXX)"
trap 'rm -r -- "$work"' EXIT
export MACOSX_DEPLOYMENT_TARGET=26.0
package="$(python3 -B -c '
import json
desc = json.load(open(".build/release/description.json"))
args, = (c["otherArguments"] for c in desc["swiftCommands"].values() if c["moduleName"] == "HalcyonUI")
print(args[args.index("-package-name") + 1])
')"
objects=()
while IFS= read -r object || [[ -n "$object" ]]; do
    case "$object" in
        */HalcyonUI.build/*|*/HalcyonAppearance.build/*|*/HalcyonEvents.build/*|*/OfflineMetrics.build/*)
            objects+=("$object") ;;
    esac
done < .build/release/halcyon-ui-check.product/Objects.LinkFileList
xcrun swiftc -O -whole-module-optimization -swift-version 6 -strict-concurrency=complete \
    -warnings-as-errors -package-name "$package" -module-name OutlineProbe -parse-as-library \
    -I .build/release/Modules apps/wm-session/OutlineSurfaces.swift tests/bench/Outline.swift \
    "${objects[@]}" -o "$work/outline"
"$work/outline" "$1"
