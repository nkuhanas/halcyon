#!/bin/bash
# Additional standalone platform control. Keep the original lab binaries unchanged.
set -eu -o pipefail
cd "$(dirname "$0")"
o=$1
[[ "$o" = /* && -d "$o" && -f "$o/meter.o" && "$o" != *" "* ]] || exit 64
export MACOSX_DEPLOYMENT_TARGET=26.0 SDKROOT
SDKROOT=$(xcrun --sdk macosx --show-sdk-path)
xcrun swiftc -swift-version 6 -strict-concurrency=complete -O -whole-module-optimization -parse-as-library -warnings-as-errors -import-objc-header Lab.h Interop.swift "$o/meter.o" -o "$o/interop-sw"
rustc --edition=2024 -Dwarnings -C opt-level=3 -C codegen-units=1 -C overflow-checks=yes -C panic=abort -C link-arg="$o/meter.o" interop.rs -o "$o/interop-rs"
for name in interop-sw interop-rs; do
    codesign --verify --strict "$o/$name"
done
