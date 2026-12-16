#!/bin/bash
# All automated cases operate on scripted peers, test-only local transports
# and private software bitmaps. Never enter an AppKit loop or touch the WM.
set -euo pipefail
cd "$(dirname "$0")/.."
if (( $# )); then
    printf 'usage: tools/verify-shadow.sh\n' >&2
    exit 64
fi

tools/verify-offline.sh
printf '\n== Three reviewed failures, pinned prior tree ==\n'
tests/shadow-review/reproduce.sh

for mode in debug release qualified-address/debug qualified-thread/debug; do
    printf '\n== Shadow checks · %s ==\n' "$mode"
    bin=".build/$mode"
    "$bin/halcyon-workflows-check"
    "$bin/halcyon-inventory-check"
    "$bin/halcyon-shadow-check"
    "$bin/halcyon-delegation-ipc-check"
done
.build/release/halcyon-inventory-check idle 4 >/dev/null
for windows in 30 150 1000; do
    .build/release/halcyon-inventory-check activity 2 "$windows" >/dev/null
done
printf 'PASS · scheduled native observation and gap recovery with injected providers\n'
python3 -B tests/verify_shadow.py
tools/profile-shadow.sh check >/dev/null
printf '\n== Shadow archive integrity and source attribution ==\n'
python3 -B docs/phases/Shadow/verify.py --compare-preview
git diff --check
printf '\nPASS · automated native shadow gates. Live paths and presentation remain owner-run.\n'
