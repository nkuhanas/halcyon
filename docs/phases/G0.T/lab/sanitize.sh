#!/bin/bash
# Diagnostic builds only. Leave them out of timing results.
set -eu -o pipefail
cd "$(dirname "$0")"
o=${1:?absolute private scratch directory}
[[ "$o" = /* && -d "$o" ]] || exit 64
export MACOSX_DEPLOYMENT_TARGET=26.0
unset HAL_LAB_ALLOCS
for san in address thread; do
    c=(xcrun clang -g -O1 -fno-omit-frame-pointer "-fsanitize=$san")
    s=(xcrun swiftc -g -Onone -swift-version 6 -parse-as-library -import-objc-header Lab.h "-sanitize=$san")
    "${c[@]}" -c Meter.c -o "$o/meter-$san.o"
    "${c[@]}" -c Feed.c -o "$o/feed-$san.o"
    if [[ "$san" = address ]]; then
        "${s[@]}" Graph.swift Tree.swift Engine.swift "$o/meter-$san.o" -o "$o/core-$san"
        HAL_LAB_ORACLE=1 "$o/core-$san" 2 > /dev/null
        "${c[@]}" IPC.c "$o/meter-$san.o" -o "$o/ipc-$san"
        "$o/ipc-$san" 2 unix >/dev/null
    fi
    "${s[@]}" Graph.swift Events.swift "$o/meter-$san.o" "$o/feed-$san.o" -o "$o/events-$san"
    "$o/events-$san" 2 paced > /dev/null
    "$o/events-$san" 2 flood > /dev/null
    echo "$san diagnostic completed"
done
