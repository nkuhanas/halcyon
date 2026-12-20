# Window manager measurements

[Resident WM and latest-destination checks](resident/README.md) · [Login decision D32](../../../deltas/HAL-DELTA-0011.md)

[How to try it](../../phases/WindowManager/README.md) · [Owner decision](../../../deltas/HAL-DELTA-0010.md) · [Existing budgets](../../phases/G0.T/budgets.md)

## Supervised handoff on 2026-12-15 Pacific

Release `d5b6fd32905aff1e132d8e40137071daf7f9976f`, Swift 6.3.3 in Swift 6 mode with strict concurrency, SwiftPM `-c release`, macOS SDK 26.5. Apple M5, 16 GiB, macOS 26.6.2. Two physical displays with 2× and 1× scale. One run, no warmup. The first layout includes cold AX and AppKit costs. All numbers below are task counters or monotonic intervals.

[Source revisions](sources.json) · [Trial record](trial.json) · [Initial two-minute sample](initial.json) · [Release repeat](repeat.json) · [Short intervals](intervals.json)

| Work | Result |
| --- | --- |
| Start pause to independent confirmation of return | 3,576 ms, including 167 ms for return and confirmation |
| Live placement and independent readback | 13/13 completed, 22 changed window frames. Median 30.981 ms, range 20.355–81.702 ms across unlike operations |
| First tile, split, swap | 81.702, 27.735, 26.145 ms |
| Solo and undo | 52.799, 40.997 ms |
| Send, select, return transfer, reunite | 29.560, 28.763, 20.355, 35.365 ms |
| Fullscreen and undo | 34.770, 38.832 ms |
| Float and retile | 29.860, 30.981 ms |
| Recovery | 12/12 original window frames within two points, fresh matching homes and visibility, original foreground app. All Halcyon trial children gone |

A changed frame can take multiple AX messages. Each step includes the live reads, Swift work, platform calls, any settling reads and the commit. It excludes the 175 ms demonstration pacing between steps. No physical input, visible presentation, sustained cadence or idle WM latency was measured. Do not compare these figures directly to the proposed 5 ms normalized event-to-submission budget.

### Process costs

| Processes | Samples / seconds | CPU, % of one core | Median / maximum physical MiB | Interrupt / package-idle wakeups per second |
| --- | ---: | ---: | ---: | ---: |
| AeroSpace enabled, initial reference | 481 / 123.070 | 1.562 | 30.53 / 73.17 | 2.34 / 0.32 |
| AeroSpace enabled, release repeat | 481 / 121.524 | 11.104 | 31.02 / 73.72 | 19.36 / 0.89 |
| Enabled, 30 s attempt 1 | 121 / 30.372 | 8.940 | 31.06 / 73.67 | 15.21 / 0.95 |
| Enabled, 30 s attempt 2 | No sample | First passive mode report timed out | — | — |
| Enabled, 30 s attempt 3 | 121 / 30.408 | 5.978 | 30.99 / 73.63 | 3.95 / 0.23 |
| Enabled, 30 s attempt 4 | 121 / 30.360 | 13.386 | 33.36 / 74.13 | 16.77 / 0.59 |
| Guardian and native writer | 21 / 2.685 | 6.930 | 18.45 / 54.47 | 187.31 / 11.54 |
| Two compatibility subscriptions | 21 / 2.685 | 0.000 | 5.25 / 5.25 | 0 / 0 |
| Paused AeroSpace | 22 / 2.881 | 0.037 | 30.61 / 72.91 | 2.08 / 0 |
| Separate test app with two large windows | 22 / 2.881 | 5.964 | 132.81 / 177.38 | 29.15 / 1.74 |

The controller was actively changing geometry. Its CPU and wakeup rates exceeded the initial reference. Enabled AeroSpace varied substantially across samples. CPU in the table is direct. Reaped children added 0% initially, 0.357% in the two-minute repeat and 2.210%, 1.038% and 2.677% in the completed short runs. Attempt 2 failed before sampling, with no initial mode frame inside the 1.2 s deadline. A new status check confirmed the same enabled process. The evidence cannot isolate the reason for the delayed response. Intervals were separate starts with no workload controls.

The extra subscriptions and paused incumbent were still resident. These unequal intervals do **not** establish a reduction in live desktop CPU or memory. The two AppKit test windows account for substantial separate surface memory. Per-group medians must not be added to infer simultaneous footprint. Unrelated apps, WindowServer, the login bar, startup/exit, foreground handoff clients and existing detached helpers are excluded from the short active intervals.

Sampling uses libproc `RUSAGE_INFO_V6` and Mach timebase conversion. The guardian samples members with matching process births on received progress and heartbeats. Rates use the first and last successful sample of each group. The initial reference sampled the enabled AeroSpace process at approximately 250 ms spacing with a passive mode guard. It was taken during development before the final eligibility checks were committed. Neither run measures full incumbent helper or system energy cost. Compare matched steady runs, including detached helpers, before drawing a savings conclusion.

## Cost of leaving the workspace helpers

[Paired workload](workspace.json) · [Repeat after adding timing counters](instrumented.json) · [Test harness](../../../tests/bench/wm.py)

The legacy path runs two pinned shell files from dotfiles revision `8f06bd3fe730021d053184213ada01cdf9283ac7` in a private directory. Each request starts the usual helper, publishes its intent, delivers to a recording stand-in and settles. The harness checks every delivery, the settled token and the chosen workspace. The Swift path goes through `Transactions.apply` using two synthetic displays and an independent in-memory frame port. It checks workspace, membership, frame count and all committed operations. There are no vendor calls, real keypresses, cursor movements, Accessibility calls or WindowServer effects on either side.

Both run the same two banks in the order 2–10, 1, 12–20, 11. Warm up 20 times, measure 200 sequential requests. The legacy timer includes process start, IPC substitute and filesystem writes, ending at child exit. The controller is already running on the Swift side. It includes reads, layout, synthetic submission and verification. Quantiles are nearest rank.

| 200 requests completed | Median | p95 | p99 | Maximum | CPU for loop |
| --- | ---: | ---: | ---: | ---: | ---: |
| Legacy helper and recording shim | 40.211 ms | 53.996 ms | 64.430 ms | 98.979 ms | 6,395.325 ms reaped children |
| Swift with 30 windows | 0.060 ms | 0.071 ms | 0.103 ms | 0.157 ms | 12.338 ms Swift process |
| Swift repeat | 0.061 ms | 0.072 ms | 0.118 ms | 0.127 ms | 12.528 ms Swift process |

This quantifies the cost of starting and coordinating shell helpers that Halcyon avoids. The difference cannot predict the time to actually display another workspace. The Swift loop excludes the Carbon receiver, controller IPC, live eligibility checks and actual focus. It does not touch the pointer.

| Longer run | Windows | Completed / offered | Changed frames | Planning p95 | Synthetic transaction p95 / maximum |
| --- | ---: | ---: | ---: | ---: | ---: |
| `cdbdb24` | 30 | 5,000 / 5,000 | 15,000 | 45.083 µs | 66.625 / 237.375 µs |
| `cdbdb24` | 96 | 5,000 / 5,000 | 48,000 | 101.167 µs | 156.625 / 279.167 µs |
| `231b34d` | 30 | 5,000 / 5,000 | 15,000 | 43.584 µs | 65.291 / 213.459 µs |
| `231b34d` | 96 | 5,000 / 5,000 | 48,000 | 99.000 µs | 154.166 / 296.542 µs |

Only the 30-window planning intervals map directly to the ordinary 500 µs p95 budget. The 96-window row exercises the current session limit. It is below G0.T's 150-window heavy tier. No sustained idle, full application mix, visible-input deadline or energy result follows. The critical unknown is application response and frame verification under ordinary use. Compare matched sessions before considering a startup change.

## Reproduction

`python3 -B tests/wm_performance.py` checks the [hashes](SHA256SUMS), workloads, trial results and return accounting. Add `--require-targets` for a separate numerical gate. An integrity failure exits 1. A missed measured target exits 2 in strict mode. With a release build of `halcyon-wm-check`, `--measure` also times the current no-effect Swift loop. The paired workload came from the legacy comparison in [`tests/bench/wm.py`](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/bench/wm.py). It was removed on 2026-12-18 with the AeroSpace import.

The incumbent samples came from `tools/wm.sh baseline 120`. The short trial came from `.build/release/halcyon-wm prove` after safety checks. Neither command exists in the current build. The [last revision with the baseline](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tools/wm.sh) records the sampled process set. The [guide](../../phases/WindowManager/README.md#earlier-d31-timed-proof-on-the-mac) keeps the proof's outcome.
