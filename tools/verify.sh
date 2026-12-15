#!/bin/bash
# Offline. No login, display, provider, socket endpoint or helper process required.
set -euo pipefail
cd "$(dirname "$0")/.."
xcrun swiftc --version
xcrun swift package --version
xcrun --sdk macosx --show-sdk-build-version
for config in debug release; do
    tools/build.sh "$config"
    product=".build/$config"
    "$product/halcyon-check" core
    python3 -B tests/oracle.py "$product/halcyon-check"
    python3 -B tests/oracle.py "$product/halcyon-check" --start 281090041
    python3 -B tests/oracle.py "$product/halcyon-check" --start 1519994040
    codesign --verify --strict "$product/halcyon"
    codesign --verify --strict "$product/halcyon-check"
done
python3 -B tests/verify.py
python3 -B tests/graphics/scenario.py
# Check the historical R1 aggregate archive. Use --require-targets separately
# to enforce measured budgets, including the recorded admission misses.
python3 -B tests/evidence.py
git diff --check
