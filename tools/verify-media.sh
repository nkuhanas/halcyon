#!/bin/bash
# Synthetic private media only. Never opens the app, a capture or the general clipboard.
set -euo pipefail
cd "$(dirname "$0")/.."
if (( $# )); then exit 64; fi
umask 077
for mode in debug release; do
    tools/build.sh "$mode" halcyon-media
    tools/build.sh "$mode" halcyon-media-check
    codesign --verify --strict ".build/$mode/halcyon-media"
    ".build/$mode/halcyon-media-check"
    python3 -B tests/verify_media.py ".build/$mode"
done
git diff --check
echo "PASS · offline media editing"
