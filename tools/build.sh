#!/bin/bash
# Terminal-only reproducible SwiftPM build. Never select a developer directory globally.
set -euo pipefail
cd "$(dirname "$0")/.."
configuration="${1:-release}"
case "$configuration" in
    debug|release) ;;
    *) printf 'usage: tools/build.sh [debug|release]\n' >&2; exit 64 ;;
esac
export MACOSX_DEPLOYMENT_TARGET=26.0
compiler="$(xcrun swiftc --version)"
sdk="$(xcrun --sdk macosx --show-sdk-version)"
if [[ "$(uname -m)" != arm64 || "$compiler" != *"Apple Swift version 6.3.3 "* || "$sdk" != 26.5 ]]; then
    printf 'Expected Apple Silicon, Swift 6.3.3 and the macOS 26.5 SDK. Found %s, %s, SDK %s.\n' \
        "$(uname -m)" "$compiler" "$sdk" >&2
    exit 2
fi
xcrun swift build --disable-automatic-resolution --disable-dependency-cache \
    -Xswiftc -warnings-as-errors -Xswiftc -strict-concurrency=complete -c "$configuration"
