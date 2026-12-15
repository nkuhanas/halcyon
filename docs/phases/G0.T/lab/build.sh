#!/bin/bash
# Isolated laboratory executables only. No installation, activation or network.
set -eu -o pipefail
cd "$(dirname "$0")"
: "${1:?pass the absolute path of a private temporary output directory}"
o=$1
[[ "$o" = /* && -d "$o" && "$o" != *" "* ]] || exit 64
# Use a new directory so Cargo cannot reuse an executable linked to stale external C objects.
[[ ! -e "$o/target" ]] || { echo "Use a fresh scratch directory" >&2; exit 65; }
export MACOSX_DEPLOYMENT_TARGET=26.0 CARGO_NET_OFFLINE=true CARGO_TARGET_DIR="$o/target" CARGO_HOME="$o/cargo"
export SDKROOT
SDKROOT=$(xcrun --sdk macosx --show-sdk-path)
s=(xcrun swiftc -swift-version 6 -strict-concurrency=complete -O -whole-module-optimization -parse-as-library -warnings-as-errors -import-objc-header Lab.h)
# Diagnostic variant only. Never apply to the measured binaries or to production debug-symbol policy.
case "${2:-}" in
  "") ;;
  --repeatability)
    export SWIFT_DETERMINISTIC_HASHING=1
    s+=(-num-threads 1 -Xlinker -S)
    ;;
  *) exit 64 ;;
esac
c=(xcrun clang -O3 -Wall -Wextra -Werror)
"${c[@]}" -c Meter.c -o "$o/meter.o"
"${c[@]}" -DCALIBRATE Meter.c -o "$o/calibrate"
"${c[@]}" -c Feed.c -o "$o/feed.o"
"${s[@]}" Graph.swift Events.swift "$o/meter.o" "$o/feed.o" -o "$o/events"
RUSTFLAGS="-Dwarnings -C link-arg=$o/meter.o -C link-arg=$o/feed.o" cargo build --locked --offline --release
cp "$o/target/release/rustcore" "$o/rustcore"
lib="$o/target/release/libgt_fixture.a"
core=(Graph.swift Tree.swift Engine.swift "$o/meter.o")
"${s[@]}" "${core[@]}" -o "$o/swiftcore"
"${s[@]}" -D BRIDGE "${core[@]}" "$lib" "$o/feed.o" -o "$o/bridge"

"${c[@]}" IPC.c "$o/meter.o" -o "$o/ipc"
"${c[@]}" -fobjc-arc -framework Foundation Anonymous.m "$o/meter.o" -o "$o/xpclab"

"${s[@]}" Graph.swift Scheduling.swift "$o/meter.o" -o "$o/scheduling"

"${s[@]}" -D PIPELINE "${core[@]}" Shell.swift "$lib" "$o/feed.o" -o "$o/shell"

"${s[@]}" Native.swift "$o/meter.o" -o "$o/platform"

"${s[@]}" -D CAPTURE Native.swift Frames.swift "$o/meter.o" -o "$o/frames"

"${s[@]}" -D GRAPHICAL Native.swift Frames.swift Graphical.swift "$o/meter.o" -o "$o/graphical"

"${c[@]}" -framework CoreFoundation -framework Security Peer.c "$o/meter.o" -o "$o/peer"

"${s[@]}" -D PIPELINE "${core[@]}" Circuit.swift "$lib" "$o/feed.o" -o "$o/circuit"
