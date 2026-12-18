# Keyboard replacement · 2026-12-17 Pacific

[Decision and live checks](../../deltas/HAL-DELTA-0030.md) · [Input profile](../../../profiles/README.md#keyboard) · [Build and workload identities](sources.json) · [Recompute](../../../tests/keyboard_cost.py)

**59.49 MiB less physical memory for the login input components** on the reference M5 MacBook Pro, 16 GiB, macOS 26.6.2. This compares both input duties. Halcyon was already running the pointer service. The old total adds the two Karabiner user processes to that service. The new total includes the mapping guardian exactly once. Three additional vendor system processes were removed. Their memory cannot be counted in the physical footprint comparison.

## Live input components

Each row averages two consecutive intervals of about 60 seconds. Each interval has 241 samples at a requested spacing of 250 ms. Memory is the mean of interval medians. For the first row, sum the separate component medians. CPU is direct task time as a percentage of one logical core. RSS can count shared pages repeatedly.

| State | Physical MiB | RSS MiB | CPU % | Interrupt wakes/s | Package idle wakes/s |
| --- | ---: | ---: | ---: | ---: | ---: |
| Pointer service + Karabiner login pair | 74.16 | 50.38 | 0.2396 | 6.0385 | 0.7404 |
| Native, during first physical checks | 13.90 | 37.88 | 0.1494 | 0.3785 | 0.0165 |
| Native, after uninstall | 14.13 | 36.59 | 0.0462 | 0.0082 | 0 |
| Native, refreshed build | 14.67 | 44.78 | 0.0289 | 0.0082 | 0 |

The final two Input intervals peaked at 15.03 and 14.72 MiB. Of the final 14.67 MiB average, the guardian accounted for 5.02 MiB. It blocks on the lifetime pipe and recorded zero CPU at the sampler's resolution. [The collector](../../../tests/bench/desktop.py) requires the same members before and after, a ready keyboard link, the same desktop revision and both rails confirmed. It rejects incomplete cohorts.

The [separate system sampler](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/bench/keyboard_services.py) reads three fixed service names outside the login UID, using cumulative CPU in 10 ms increments and RSS at three boundaries. Before migration those services used 0.9573% CPU and 20.05–20.11 MiB RSS. They still used 0.1665% CPU during the switch, with RSS of 30.64, 15.58 and 15.52 MiB. Both subsequent runs saw zero services. These intervals are independent of the login sampler. Neither physical footprint nor wakeup data was available for those services.

## Whole observed desktop

These are directly sampled group medians across the WM, bar, their helpers and the login input components. Child CPU is separately accounted time for reaped children. The group excludes open applications, WindowServer, the three protected services and the sampler.

| State | Physical MiB | RSS MiB | CPU % | Child CPU % | Interrupt wakes/s | Package idle wakes/s |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Before | 114.40 | 147.31 | 2.014 | 0.484 | 32.16 | 3.80 |
| During switch | 55.29 | 138.56 | 2.862 | 0.548 | 50.22 | 7.05 |
| After uninstall | 57.22 | 134.84 | 1.735 | 0.538 | 25.97 | 3.09 |
| After refresh | 57.79 | 135.62 | 1.808 | 0.506 | 26.68 | 4.85 |

All four runs used the built-in keyboard and two displays. The initial switch included owner interaction. The refreshed measurement was quieter. The later admission samples are separate. No attempt was made to reproduce the same keystrokes or to idle unrelated applications. Package idle wakeups rose by 1.05/s for the group between the first and last runs. Most occurred in the WM. Short intervals only support a cost observation. They cannot establish an energy saving or a causal speedup over Karabiner.

## Responsiveness

[Real owner requests](admission.jsonl) measured the signed Input process from a resolved desktop action immediately before submission through receipt of WM admission. Both ends of the measurement use `CLOCK_MONOTONIC_RAW` in Input. The interval includes local transport and WM intake. It excludes keyboard scanning, event delivery, rule lookup, layout, application response and display presentation. WM admission permits subsequent supersession. A successful receipt alone cannot verify a window effect.

| Cumulative admitted | Median ms | p95 ms | Max ms | Refused | Uncertain | Pending | Interrupted |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 35 | 1.075 | 2.877 | 3.591 | 0 | 0 | 0 | 0 |
| 48 | 1.140 | 3.652 | 5.639 | 0 | 0 | 0 | 0 |

The second snapshot includes the first. No utility failures were reported. Failed or unanswered requests have separate counters and never enter these quantiles. The [bounded sample](../../../packages/input/KeyPreferences.swift) keeps up to 256 completed durations, reports nearest-rank p95 from 20 samples and p99 from 100, and writes only aggregates. There is no comparable historical round-trip series. This is distinct from the G0.T internal admission target and from visible response.

The [synthetic policy workload](../../../tests/keyboard/Workload.swift) times 70 transitions in each batch. Repeat ten times an ordinary key down/up, Caps down, digit down/repeat/up and Caps up. Check exactly one WM action per chord, including warmup. Each of three separate release processes ran 500 warmup and 10,000 measured batches. The checker uses `CLOCK_UPTIME_RAW` around the entire batch, including assertions and timer overhead, with no device or socket.

| Map | Median µs per batch, range | p95 µs, range | p99 µs, range | Highest µs |
| --- | ---: | ---: | ---: | ---: |
| [Independent fixture](fixture.jsonl) | 4.500–4.584 | 5.500–5.625 | 5.958–10.208 | 82.000 |
| [711 positions, 203 groups](full-map.jsonl) | 4.584–4.667 | 5.583–5.709 | 5.958–10.417 | 108.416 |

## Reproduce

Run from the repository root. The offline checks preserve all four cohorts and require no private data.

```sh
python3 -B tests/keyboard_cost.py
(cd docs/performance/keyboard && shasum -a 256 -c SHA256SUMS)
tools/build.sh release halcyon-keyboard-check
for i in 1 2 3; do .build/release/halcyon-keyboard-check benchmark; done
```

For an explicit local policy check, pass the private map directly in memory. The batch expects Caps+7 to resolve to a WM action. The result contains timing and counts only.

```sh
for i in 1 2 3; do
  python3 -IB -c 'import json, pathlib
p = pathlib.Path("profiles/local")
print(json.dumps(dict(keyboard=json.loads((p/"keyboard.json").read_bytes()),
    routes=list(json.loads((p/"profile.json").read_bytes())["bindings"].values()))))' |
    .build/release/halcyon-keyboard-check benchmark-map
done
```

On an enrolled desktop, the following commands explicitly observe the running cohort. The first takes about two minutes. Use the final command after normal navigation. No collector starts a missing service.

```sh
tools/profile-desktop.sh --live --keyboard
tools/apps.sh keyboard status
```

The archived service rows came from a sampler for the retired Karabiner daemons. The [last revision with it](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/bench/keyboard_services.py) can read them again.

Use the archived before data for future comparisons. The original `--karabiner` collector was removed on 2026-12-18. The [last revision with it](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/bench/desktop.py) recorded the before rows. Never restart a vendor to rerun a baseline. The checksums and accounting checks establish artifact integrity and coverage only. The [original budgets](../../phases/G0.T/budgets.md) remain unchanged.
