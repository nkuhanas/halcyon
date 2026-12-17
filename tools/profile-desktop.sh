#!/bin/bash
# Explicit read-only cost comparison. Fixed process graph, two minute-long
# intervals. Only aggregate measurements are emitted, never names or PIDs.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ${1:-} != --live || $# -gt 2 || (${2:---input} != --input && ${2:---input} != --linearmouse && ${2:---input} != --karabiner && ${2:---input} != --keyboard && ${2:---input} != --legacy-awake && ${2:---input} != --native-awake) ]]; then
    echo 'Usage: tools/profile-desktop.sh --live [--input|--linearmouse|--karabiner|--keyboard|--legacy-awake|--native-awake] > desktop.jsonl' >&2
    exit 64
fi
umask 077
work="$(mktemp -d "${TMPDIR:-/tmp}/halcyon-desktop-cost.XXXXXXXX")"
trap 'rm -r -- "$work"' EXIT
export MACOSX_DEPLOYMENT_TARGET=26.0
xcrun swiftc -O -swift-version 6 -strict-concurrency=complete -warnings-as-errors \
    tests/bench/BarCost.swift -o "$work/measure"
shift
python3 -IB tests/bench/desktop.py "$work/measure" "$@"
