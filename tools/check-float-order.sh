#!/bin/bash
# Opt-in ordering checks against disposable peers. No provided target.
# --check-order leaves the focus alone. --check-focus takes the keyboard for about two seconds.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 1 || ( $1 != --check-order && $1 != --check-focus ) ]]; then
    echo "usage: tools/check-float-order.sh --check-order | --check-focus" >&2; exit 64
fi
umask 077
scratch="$(mktemp -d "${TMPDIR:-/tmp}/halcyon-float.XXXXXXXX")"
trap 'rm -r -- "$scratch"' EXIT
export MACOSX_DEPLOYMENT_TARGET=26.0
args=(-O -parse-as-library -swift-version 6 -strict-concurrency=complete -warnings-as-errors -package-name Halcyon)
if [[ $1 == --check-focus ]]; then
    xcrun swiftc "${args[@]}" apps/wm-session/QuietFocus.swift tests/bench/TileFocus.swift -o "$scratch/check"
    mkdir -p .build
    "$scratch/check" | tee .build/float-focus.txt
    exit
fi
xcrun swiftc "${args[@]}" -enable-testing -module-name HalcyonUI packages/ui/WorkspaceWindow.swift \
    -emit-module -emit-module-path "$scratch/HalcyonUI.swiftmodule" -emit-object -o "$scratch/Window.o"
xcrun swiftc "${args[@]}" -I "$scratch" "$scratch/Window.o" apps/wm-session/LayerAction.swift \
    tests/bench/FloatOrder.swift -o "$scratch/check"
"$scratch/check" --check-order
