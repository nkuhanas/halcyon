#!/bin/bash
# Assert the three reviewed failures without checking out the old branch.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/halcyon-reviewed.XXXXXXXX")
trap 'rm -r "$work"' EXIT
mkdir "$work/source"
git -C "$root" archive 4f8672ff214d04c7cd28e7c3c494ec5120d72dad | tar -x -C "$work/source"
cd "$work/source"
tools/build.sh debug halcyon-desktop-check >&2
export MACOSX_DEPLOYMENT_TARGET=26.0
xcrun swiftc -parse-as-library -swift-version 6 -strict-concurrency=complete -warnings-as-errors \
    -package-name source -I .build/debug/Modules \
    .build/debug/{DesktopCore,Delegation,WindowPlanner,PlatformSimulator,OfflineDesktop}.build/*.swift.o \
    "$root/tests/shadow-review/Baseline.swift" -o "$work/reproduce"
"$work/reproduce"
