#!/bin/bash
# Explicit read-only sampling. Never load a service or change which bar runs.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 1 || "$1" != --live ]]; then
    echo "usage: tools/profile-bar.sh --live > windows.jsonl" >&2
    exit 64
fi
umask 077
scratch="$(mktemp -d "${TMPDIR:-/tmp}/halcyon-bar-profile.XXXXXXXX")"
trap 'rm -r -- "$scratch"' EXIT
export MACOSX_DEPLOYMENT_TARGET=26.0
xcrun swiftc -O -swift-version 6 -strict-concurrency=complete -warnings-as-errors \
    tests/bench/BarCost.swift -o "$scratch/cost"

members() {
    /usr/bin/pgrep -x -U "$UID" "$1" | /usr/bin/sort -n || :
}
native="$(members halcyon-bar)"
prior="$(members sketchybar)"
pids=()
while read -r pid; do
    [[ "$pid" =~ ^[1-9][0-9]*$ ]] && pids+=("$pid")
done <<< "$native"
if (( ${#pids[@]} != 2 )); then
    echo "Expected a running Halcyon bar and its supervisor." >&2
    exit 1
fi
if [[ -n "$prior" ]]; then
    [[ "$prior" =~ ^[1-9][0-9]*$ ]] || exit 1
    pids+=("$prior")
fi

echo "Measuring ${#pids[@]} processes for 10 intervals. Bar status goes to stderr." >&2
tools/bar.sh status --json >&2
"$scratch/cost" --cohort "${pids[@]}" > "$scratch/windows"
tools/bar.sh status --json >&2
if [[ "$(members halcyon-bar)" != "$native" || "$(members sketchybar)" != "$prior" ]]; then
    echo "Bar processes changed. Discarding this run." >&2
    exit 1
fi
python3 -B tests/bar_performance.py "$scratch/windows" >&2
cat "$scratch/windows"
