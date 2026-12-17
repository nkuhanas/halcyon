# Preserving workspace assignments across display changes

2026-12-16 Pacific · Apple M5, 16 GiB · macOS 26.6.2 · Apple Swift 6.3.3 · macOS 26.5 SDK · SwiftPM release

| Build | Source |
|---|---|
| Before | `b14c66799ed82a22603565059f040ae56c85abd2` |
| With recovery | `89e875f44dfcae2b131f9fda323a69212686a3c8` |

## Evidence for the fix

Two topology interruptions about nine seconds apart preceded a live loss of three assignments. All three ordinary windows were still open in parking positions. The old logs could not identify which windows were unavailable during either interruption or why. That limits attribution of this particular incident.

A separate **headless reproduction** on the earlier revision used five synthetic windows. The first restart supplied only two matches to the transaction owner. The old checkpoint callback saved those two. When all five became eligible the next time, only two could recover their homes. Neither rejoin wrote a frame. This isolated the loss after matching, independent of the cause of a missing match.

The [current regression](../../../tests/wm/HomeRecovery.swift) exercises the real coalescing writer with a private destination. It folds two screens to one, retains three missing assignments through 40 edits, restores both banks, joins one late window and restarts with the remaining two available. Five of five recover the correct slots. A separate case retains all 96 hints on a completely empty read. Other cases cover a suspended float, a departed sibling, a disappeared parking edge, process reuse, unstable measurements, conflicting arrivals, user preemption and a fresh explicit reveal.

**Live evidence** covers an owner-directed recovery and a subsequent signed WM update on two displays. The update preserved all five window lifetimes, workspace numbers, floating modes, visible slots and logical selection. The old WM's stop to the new WM's ready entry took 761 ms once, including installation work after stop. Both bars confirmed fresh banks and all 56 WM shortcut registrations returned. The first health sample showed no pending homes or checkpoint failure. No physical disconnect, forced permission failure, application restart or injected keyboard event was used for qualification. A physical unplug and reconnect with a slow app remains a separate check.

With five active assignments including three parked windows, the compact JSON checkpoint increased from 1,129 to 1,282 bytes. Removing the three saved parking bounds from an in-memory copy of the new sample accounted for the 153-byte difference. No identity, frame or live checkpoint is included here.

A clean checkout of the recovery revision passed `tools/verify-wm.sh`, `tools/verify-activity.sh` and `tools/verify-shadow.sh`, including the sanitizer runs. Historical R1 archive integrity passed. Both historical R1 strict numerical verifiers still exit 2. This change makes no claim about those earlier misses.

## Live resource cost after the update

[Two aggregate samples](reconnect.jsonl) cover the same four processes throughout. Each interval lasted about 61 seconds with 241 observations. Both bars were current on two displays. User activity was uncontrolled and the independent clean checkout was building and testing concurrently. These are operating costs under that workload. There is no matched idle baseline or measurement of a physical reconnect here.

CPU is a percentage of one core. Reaped child CPU is shown separately. Wakeups are task counters per second. Physical memory sums the sampled process footprints. RSS can count shared pages multiple times.

| Interval | Processes | CPU % | Reaped % | Interrupt wakes/s | Package idle wakes/s | Physical p50 / max MiB | RSS p50 MiB |
|---|---|---:|---:|---:|---:|---:|---:|
| 1 | WM and guard | 0.969 | 0 | 22.113 | 2.656 | 17.017 / 17.032 | 47.125 |
| 1 | WM, bar and both supervisors | 1.399 | 0.353 | 24.752 | 3.082 | 63.815 / 64.331 | 116.484 |
| 2 | WM and guard | 0.848 | 0 | 22.242 | 2.409 | 17.017 / 17.017 | 47.062 |
| 2 | WM, bar and both supervisors | 1.215 | 0.373 | 24.832 | 2.639 | 63.815 / 63.846 | 111.297 |

One of 482 combined samples exceeded 64 MiB. Use `tools/profile-desktop.sh --live` for a fresh read-only sample on the installed pair. To verify the archived file from the repository root without observing the desktop, run the following.

```bash
PYTHONPATH=tests python3 -B - <<'PY'
import hashlib
from pathlib import Path
from outline_cost import check_pair
path = Path("docs/performance/wm/reconnect.jsonl")
assert __debug__ and hashlib.sha256(path.read_bytes()).hexdigest() == "d544c031e6ba99315821f5fa3528bfc467b862a9fc2db77e83a06d2c2e8736f4"
check_pair(path)
PY
```

## Cost on the ordinary switch path

Six paired release trials per size, alternating which build ran first. Each trial warmed up with 20 selections and then measured 250 traversals of both banks, 5,000 selections per trial. Each row covers 30,000 offered, admitted and completed requests with zero unresolved operations. The [fixture](../../../tests/wm/Bench.swift) checks the requested slot after every navigation and the final membership, frame-change count and visible banks. The 30-window trials each changed 15,000 frames, the 96-window trials 48,000.

Latency values in µs are nearest-rank percentiles over the pooled requests. CPU per request, end-of-run physical footprint and resident set are medians across the six trials. Includes the owner inbox, Swift layout transaction and synthetic frame port. Excludes Accessibility, WindowServer, keyboard delivery, presentation, checkpoint I/O, retry latency and live task costs.

| Build | Windows | Plan p95 | Transaction p50 | p95 | p99 | Max | CPU µs/request | Physical MiB | RSS MiB |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Before | 30 | 46.125 | 64.875 | 73.041 | 131.375 | 4790.208 | 66.034 | 2.891 | 10.641 |
| With recovery | 30 | 44.875 | 65.750 | 71.916 | 80.958 | 647.000 | 66.498 | 2.922 | 10.672 |
| Before | 96 | 98.750 | 161.292 | 168.291 | 184.459 | 1399.708 | 162.450 | 3.282 | 11.047 |
| With recovery | 96 | 114.709 | 161.292 | 189.333 | 212.625 | 1884.292 | 161.597 | 3.446 | 11.211 |

The ordinary plan stayed below the 500 µs target in both builds. The median trial p95 for the full transaction changed from 72.292 to 72.229 µs at 30 windows. At 96 windows the pooled p95 rose by 21.042 µs. The median trial p95 stayed close, with one slower trial on the recovery build. These samples show variability and do not establish a general speedup.

| Build | Windows | Transaction p95 per trial in run order, µs |
|---|---:|---|
| Before | 30 | 72.125, 67.250, 72.459, 77.500, 103.666, 67.792 |
| With recovery | 30 | 72.542, 73.542, 71.916, 66.292, 71.042, 73.209 |
| Before | 96 | 182.375, 165.625, 172.583, 164.542, 163.875, 168.708 |
| With recovery | 96 | 182.250, 168.000, 211.167, 165.791, 162.834, 164.542 |

## Reproduce the switch fixture

Run `tools/verify-wm.sh` on the recovery build for the disk and transaction regressions, including AddressSanitizer and ThreadSanitizer. Run `tools/verify-activity.sh` for the journal. To compare the two builds from the repository root, use temporary source trees and the qualification executable only.

```bash
set -euo pipefail
scratch="$(mktemp -d)"
trap 'rm -r "$scratch"' EXIT
for revision in b14c66799ed82a22603565059f040ae56c85abd2 89e875f44dfcae2b131f9fda323a69212686a3c8; do
    mkdir "$scratch/$revision"
    git archive "$revision" | tar -x -C "$scratch/$revision"
    (cd "$scratch/$revision" && tools/build.sh release halcyon-wm-check)
done
for n in 30 96; do
    for trial in 1 2 3 4 5 6; do
        if (( trial % 2 )); then order="b14c 89e8"; else order="89e8 b14c"; fi
        for prefix in $order; do
            "$scratch"/"$prefix"*/.build/release/halcyon-wm-check benchmark "$n" 250 >"$scratch/$prefix-$n-$trial.json"
        done
    done
done
python3 -B - "$scratch" <<'PY'
import json, math, statistics, sys
from pathlib import Path
def rank(v, q):
    return sorted(v)[math.ceil(q * len(v)) - 1] / 1000
for n in [30, 96]:
    for prefix in ["b14c", "89e8"]:
        runs = [json.loads(f.read_bytes()) for f in sorted(Path(sys.argv[1]).glob(f"{prefix}-{n}-*.json"))]
        assert len(runs) == 6
        for r in runs:
            assert r["windows"] == n and r["warmup"] == 20 and r["frameChanges"] == 500 * n
            assert r["requests"] == r["admitted"] == r["completed"] == 5000
            assert len(r["transactionNS"]) == len(r["planningNS"]) == 5000
        total = [value for r in runs for value in r["transactionNS"]]
        print(prefix, n, rank([v for r in runs for v in r["planningNS"]], .95),
              *(rank(total, q) for q in [.50, .95, .99, 1]),
              statistics.median(r["cpuNS"] for r in runs) / 5e6,
              *(statistics.median(r[k] for r in runs) / 2**20 for k in ["footprintBytes", "residentBytes"]))
        print("Trial p95", [rank(r["transactionNS"], .95) for r in runs])
PY
```
