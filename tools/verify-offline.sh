#!/bin/bash
# Headless qualification. Synthetic state and software bitmaps only.
# This script never calls the window launcher.
set -euo pipefail
cd "$(dirname "$0")/.."
if (( $# )); then
    printf 'usage: tools/verify-offline.sh\n' >&2
    exit 64
fi
printf '\n== Strict debug and release builds, package boundaries and archived integrity ==\n'
xcrun swiftc --version
xcrun swift package --version
xcrun --sdk macosx --show-sdk-build-version
tools/build.sh debug
tools/build.sh release
python3 -B tests/verify.py
python3 -B tests/graphics/scenario.py
# Check the historical R1 aggregate archives. Use --require-targets separately
# to enforce measured budgets, including the recorded admission misses.
python3 -B tests/evidence.py
python3 -B docs/phases/R1-review/verify.py

printf '\n== Offline planner, broker, executor, desktop and native rendering ==\n'
for mode in debug release; do
    folder=".build/$mode"
    "$folder/halcyon-plan-fixtures" tests/fixtures/planner
    "$folder/halcyon-delegation-check"
    "$folder/halcyon-simulator-check"
    "$folder/halcyon-desktop-check"
    "$folder/halcyon-preview" --verify
done
.build/release/halcyon-desktop-check stress
python3 -B tests/verify_planner.py .build/{debug,release}/halcyon-plan-fixtures
python3 -B tests/verify_offline.py
for cohort in docs/phases/Offline/{measurements,repeat}.jsonl; do
    printf 'Checking %s\n' "$cohort"
    python3 -B tests/bench/offline.py --verify "$cohort"
done

printf '\n== Sanitizers ==\n'
tools/sanitize-offline.sh

printf '\n== Historical package checks ==\n'
python3 -B docs/phases/G0.T/verify.py
history_python="${HALCYON_HISTORY_PY:-.venv/bin/python}"
if [[ -x "$history_python" ]]; then
    "$history_python" -B docs/phases/P0.0/verify_bundle.py
    "$history_python" -B docs/discovery/verify.py
elif [[ -n "${HALCYON_HISTORY_PY:-}" ]]; then
    printf 'HALCYON_HISTORY_PY must name a prepared Python executable.\n' >&2
    exit 2
else
    printf 'SKIP optional P0 schema checks. Set HALCYON_HISTORY_PY to a prepared interpreter with jsonschema.\n'
fi

# The two immutable cohorts are known to miss numerical gates. Run each strict
# verifier separately and require its documented failure class. Never promote it
# to a pass or hide a different failure in the aggregate result.
for archive in tests/evidence.py docs/phases/R1-review/verify.py; do
    status=0
    report="$(python3 -B "$archive" --require-targets)" || status=$?
    if [[ "$status" != 2 || "$report" != *'MEASURED TARGET MISSES'* ]]; then
        printf '%s\nUnexpected archive result for %s (exit %s).\n' "$report" "$archive" "$status" >&2
        exit 1
    fi
    printf 'HISTORICAL STRICT MISS · %s · exit 2\n' "$archive"
    printf '%s\n' "$report" | tail -n 1
done
git diff --check
printf '\nPASS · offline correctness checks. Both historical performance gates remain open.\n'
