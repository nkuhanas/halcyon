#!/bin/bash
# Runs every offline check, one after another, and goes on after a failure. Each keeps its output in .build/verify/.
# Like the checks it runs, it touches no live desktop, login service or installed app.
set -uo pipefail
cd "$(dirname "$0")/.."
if (( $# )); then echo 'Usage: tools/verify.sh' >&2; exit 64; fi
logs=.build/verify
rm -rf "$logs" && mkdir -p "$logs" || exit 1
failed=0

run() {
    local name="$1" from=$SECONDS result=PASS
    shift
    "$@" > "$logs/$name.log" 2>&1 < /dev/null || { result=FAIL; failed=$((failed + 1)); }
    printf '%s · %-10s %4d s\n' "$result" "$name" "$((SECONDS - from))"
    [[ "$result" == PASS ]] || { tail -n 5 "$logs/$name.log" | sed 's/^/    /'; echo "    $logs/$name.log"; }
}

built() { tools/build.sh debug "$1" && ".build/debug/$1"; }

run operations built halcyon-operations-check
run scopes built halcyon-scope-check
for script in tools/verify-*.sh; do
    case "$script" in
    # Parts of the shadow and bar checks.
    */verify-offline.sh | */verify-meters.sh) ;;
    *) name="${script##*/verify-}"; run "${name%.sh}" "$script" ;;
    esac
done
(( failed == 0 )) && echo "PASS · every check, $((SECONDS / 60)) min" || { echo "FAIL · $failed failed"; exit 1; }
