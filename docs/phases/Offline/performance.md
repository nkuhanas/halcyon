# Performance of the offline desktop

[Review guide](README.md) · [Qualification](qualification.md) · [Original budgets](../G0.T/budgets.md) · [Trial records](measurements.jsonl)

**2026-12-15 · release source `e5a27f90f4c11f4eba707dab6f8db3bc8fbda0f0`. The preview and retention binaries were built at `1d02a95930f371ac1ed30960aea8ba08a6dc7d0a`. Only the desktop benchmark driver and allocation case count changed between these revisions.** Apple M5, 16 GiB, arm64 macOS 26.6.2 (25G83), Apple Swift 6.3.3 (swiftlang-6.3.3.1.3), SwiftPM 6.3.3, macOS SDK 26.5 (25F70), deployment 26.0, `-O -whole-module-optimization -swift-version 6 -strict-concurrency=complete -warnings-as-errors`. Subsequent Swift changes added the two longer [qualification sweeps](qualification.md), a private-bitmap regression and an AppKit resize correction. The host now has access to the existing input invalidation method. The allocation trial used `fcc0b60729fe44eeefa1c451669c328ce1f66711` to include channel pressure. No timed workload or rendering algorithm changed. No visible window, live controller, screen capture or external vendor was part of a measured process.

**Read the columns as the worst trial for each statistic.** Each percentile uses nearest rank within one process. No pooling. Unless stated otherwise, three release processes per suite, fixed case order. Percentile maxima in the same row may come from different runs. All scheduled planner, bridge, render and simulator samples completed with their required checks. Receipt outcomes and authority denials are separate. All input is synthetic. The machine remained in ordinary use, without controlling power or thermal conditions. Task counters exclude other activity. Scheduler delays can affect wall tails.

## Owner path first

At tick 23 the two-display session contains seven managed windows, including hidden or allocated instances. The held case has one issued but unconfirmed model edit and one queued resize. The owner alternates ±5 percentage points on the split, then switches between slot 9 and empty slot 4 on the same panel. Every switch checks selection, visibility, visible window count and pending work. The run compares original and final tree and device state. Each action reaches the registry, planner, simulated executor, independent readback and projected view. The click case starts with finding the control, exercises press and release, and ends after the full software repaint. No AppKit event delivery or compositor wait is included.

| Path | Unit | p50 | p95 | p99 | Max |
| --- | --- | ---: | ---: | ---: | ---: |
| Owner resize and view | µs | 20.12 | 20.46 | 24.50 | 52.67 |
| Same, agent held | µs | 21.75 | 22.12 | 23.33 | 46.17 |
| Owner workspace switch and view | µs | 18.00 | 18.62 | 21.33 | 47.58 |
| Same, agent held | µs | 20.00 | 21.08 | 26.21 | 114.54 |
| Tick 25 → revoke, suspend, owner view | µs | 49.96 | 69.58 | 133.50 | 213.58 |
| Resize click through 2× bitmap | ms | 3.040 | 4.829 | 7.280 | 11.963 |
| Same, agent held | ms | 3.127 | 3.695 | 4.635 | 9.781 |

The revoke measurement starts from a copy of the primed state for each trial turn. It includes the owner tick and final projection. It excludes presentation. Trial variation exceeds the small difference between click cohorts. Agent load confers no demonstrated speedup. The full click sample can exceed an 8.33 ms period. No claim of visible 120 Hz delivery follows from a low median.

## Planning and verification

[Desktop harness](../../../tests/offline/Costs.swift) · 64 warmups, 1,000 samples per planner or owner workload, 256 per bridge case. Clock-pair p95 42 ns. No subtraction. Each fixture starts with equal nontrivial leaf widths on a synthetic canvas, balanced or deeply skewed. The request includes an independent exact membership set and observation cut. Timing includes the proposal, applicability check, application to a value and changed-instance count. Focus changes zero placements. Resize, move, join/close and no-follow send change two. A topology turn alternates between folding and reattaching at a new generation, changing every row.

**Planner p95 in µs**. Each cell gives balanced / skewed results. The last column is the highest p95 thread CPU across both shapes for that operation at 1,000 windows. These measurements include the validation cost of the fixture.

| Operation | 30 | 150 | 1,000 | 1,000 CPU |
| --- | ---: | ---: | ---: | ---: |
| Local resize | 10.08 / 7.96 | 19.08 / 19.42 | 99.08 / 100.04 | 100.17 |
| Directional focus | 5.38 / 5.38 | 13.88 / 13.92 | 72.67 / 74.46 | 74.67 |
| Directional exchange | 8.46 / 8.67 | 22.75 / 24.46 | 110.29 / 110.25 | 110.42 |
| Alternating join and close | 20.92 / 22.04 | 165.75 / 104.67 | 538.17 / 655.46 | 654.92 |
| Transfer | 22.21 / 23.04 | 99.08 / 97.46 | 573.71 / 651.33 | 651.08 |
| Topology | 38.67 / 39.33 | 122.08 / 119.42 | 627.17 / 639.12 | 637.83 |

The 500 / 1,000 / 2,000 µs p95 plan targets held. The 1,000-window balanced transfer maximum was 2,284 µs. The planner can prune unchanged placements while full evidence comparison, Swift collection copies and topology projection still scale with the inventory.

The **bridge** goes further. It constructs and cross-checks the intended scene, issues edits to the independent simulator and commits only after readback. The [standalone executor](../../../tests/simulator/Benchmark.swift) starts from a supplied desired scene, with 50 warmups and 1,000 timed commits per case. Its separately timed full readback materializes an additional image after verification. The runner samples wall and thread CPU for planner and bridge, and wall plus task CPU for the standalone executor. Do not add independently timed percentiles.

| Windows | Bridge resize p95 µs | Bridge topology p50 / p95 / p99 / max µs | Standalone executor resize / topology p95 µs |
| ---: | ---: | ---: | ---: |
| 30 | 39.96 | 78.50 / 81.88 / 88.21 / 105.12 | 8.67 / 16.83 |
| 150 | 157.08 | 295.58 / 305.33 / 325.54 / 371.42 | 42.50 / 83.25 |
| 1,000 | 1,073.46 | 1,902.33 / **1,958.58** / 1,974.00 / 1,977.88 | 245.17 / 520.12 |

**Open cost** — adding execution and verification brings the stress case close to 2 ms. Its topology CPU p95 reached 1,954.04 µs. An earlier three-run cohort had a 2,221.92 µs p95 wall time and a 6,476.96 µs maximum on the same implementation. Keep this excursion visible. The 2 ms proposal formally ends at the plan. The largest desktop harness process reached 15.20 MiB physical peak and 20.91 MiB sampled RSS. Focus on avoiding redundant whole-scene materialization before raising scale. Keep independent readback.

## Revocation under saturated channels

[Authority workload](../../../tests/delegation/Pressure.swift) · 100 warmups, 512 measured turns. Each peer holds one issued and one queued operation plus four outbound frames. One bounded ingress turn precedes each owner invalidation. The test cancels work separately and replaces one grant per turn while others stay full. Maxima of p99 across three trials, in µs, apart from the final two columns.

| Peers | Owner p99 | Preempt p99 | Cancel p99 | Revoke to fence p99 | Queue age at revoke p99 | Fence to cleanup max µs | Peak MiB |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 6 | 1.875 | 1.250 | 3.375 | 0.666 | 1,151.125 | 194.292 | 2.42 |
| 24 | 1.709 | 1.500 | 3.791 | 0.584 | 132.750 | 48.042 | 2.59 |
| 100 | 1.000 | 0.958 | 2.625 | 0.292 | 126.000 | 81.791 | 3.44 |

The foreground-invalidation path met 5 ms p99 in memory. One six-peer run had large queue tails, including 3,787 µs maximum age. This measures how long an operation was waiting when revoked, separate from the time required to fence it. The non-monotonic tails warrant longer controlled samples before extrapolating. Counters per process include setup and teardown. At 6 / 24 / 100 peers there were 2,460 / 2,496 / 2,648 offers, 612 denied per tier, 1,848 / 1,884 / 2,036 admitted, 618 / 636 / 712 issued with deliberately unknown outcomes, and 1,230 / 1,248 / 1,324 cancelled. Zero verified in this loss workload, zero stale dispatch and zero unresolved reservations. The separate success demo exercises verification. These timings exclude authentication transport, app response and human input delivery.

A separate recheck repeated `.build/release/halcyon-delegation-check benchmark` in 30 more processes. At 6 / 24 / 100 peers the largest queue-age p99 across these repeats was 23.333 / 21.333 / 29.875 µs. Zero stale or unsettled issues. The earlier noisy six-peer batch took 27.68 ms wall against 11.00 ms of task CPU. The discrepancy is measured. Its cause remains unassigned, and the first result remains in the table.

## Drawing, retention and idle

[Rendering harness](../../../apps/preview/Measurements.swift) · 1,296 × 784 points, 48 warmups, 1,000 synchronous software draws per workload. CPU is the maximum average task time per sample. Full drawings include hit targets. The two-rail workload excludes the workspace canvas and inspectors.

| Path | p50 / p95 / p99 / max ms | Mean CPU ms | Peak physical MiB |
| --- | ---: | ---: | ---: |
| Both rails 2× | 0.085 / 0.089 / 0.095 / 0.143 | 0.085 | 5.33 |
| Full 1× | 1.001 / 1.259 / 4.692 / 29.090 | 1.038 | 10.67 |
| Full 2× | 2.918 / 3.348 / 3.934 / 20.987 | 2.947 | 24.19 |
| Advance scenario and fully repaint 2× | 2.996 / 3.659 / 4.303 / 9.394 | 3.050 | 25.52 |
| Click 2× with held agent work | 3.127 / 3.695 / 4.635 / 9.781 | 3.207 | 27.08 |

Rail drawing was inside the 2 ms ordinary update reference. The render process saw up to 41.16 MiB sampled RSS. A full frame took up to 29.09 ms at 1× and 20.99 ms at 2×, each longer than a 60 Hz period. This excludes the actual AppKit window and display backing stores. The 64 MiB steady native shell budget and native-cadence missed-frame gate remain unqualified.

The [task sample](../../../tests/metrics/TaskSample.swift) uses `proc_pid_rusage` for the measuring process and allocator snapshots. Physical footprint, lifetime physical peak, RSS and live heap have different meanings. MiB uses 2²⁰ bytes. CPU percentage divides the change in user plus system CPU by elapsed monotonic time and multiplies by 100. One fully busy core is 100%. Task energy is an OS estimate, may lag the work and cannot verify system power.

- Warm with 24 complete cleanup cycles. Run 100 more including revocation, display loss, reconnect, a source gap, recovery and reset. The warmed 2× preview was 22.64 MiB, reached 23.84 MiB and settled to 22.06 MiB by 60 s. A separate 1,000-cycle run sampled physical memory every 100 cycles. It peaked at 23.92 MiB and ended at 22.14 MiB. The live block count moved from 13,026 at 100 to 13,108 at 200 and stayed there through 1,000. No claim about indefinite retention.
- Warm the 100-peer load for 10 cycles. A further 100 produced 10,000 gaps, 10,000 cancelled operations, 10,000 uncertain outcomes and zero remaining reservations. Physical footprint moved from 3.31 to 3.55 MiB and settled to 3.05 MiB at 60 s. Both 60 s checks meet the greater-of-4-MiB-or-10% retention reference.

## Allocation and earlier misses

[Profile separately](../../../tools/profile-offline.sh) using the existing G0.T process-local allocation meter in a temporary benchmark link. The calibration observed exactly 10,000 requests of 256 bytes and zero on the clock control. Production and preview binaries exclude the hook. This counts allocator notifications and requested bytes including the harness. It cannot measure object lifetimes, zero-allocation stack storage, graphics memory or energy. Discard timings from this run.

| Operation | 30 windows | 150 windows | 1,000 windows |
| --- | ---: | ---: | ---: |
| Balanced resize, notifications / requested B per turn | 17 / 28,640 | 17 / 74,792 | 17 / 505,544 |
| Balanced topology | 59.5 / 100,296 | 68.5 / 445,824 | 75.5 / 2,629,776 |
| Resize through bridge | 45 / 52,472 | 51 / 180,720 | 55 / 1,250,864 |
| Topology through bridge | 97.5 / 151,072 | 118.5 / 666,856 | 138.5 / 4,435,624 |

The seven-window owner path used 74 notifications / 27,104 B alone and 79 / 28,440 B with a held agent request. Navigation used 70 / 17,820 B or 75 / 19,156 B respectively. Revocation through the view used 159 / 76,185 B. A small count can hide large copy-on-write buffers. These are transient requests, separate from retained footprint.

For saturated delegation the instrumented process ran the same 512 turns per tier after 100 warmups. A turn includes owner preemption, a denied offer, cancellation, revoke, reconciliation and replacement. Counts include the test driver. The profile checks total admissions against all three ordinary trials, including setup and warmups. Wall and CPU columns below come from the uninstrumented batches and report the maximum for each. Both interrupt and package wake deltas were zero in all nine short active batches.

| Clients | Notifications / turn | Requested B / turn | Wall / CPU ms for 512 turns |
| ---: | ---: | ---: | ---: |
| 6 | 125 | 67,392 | 27.683 / 11.005 |
| 24 | 125 | 67,392 | 13.035 / 10.610 |
| 100 | 127.19 | 67,532 | 14.772 / 13.497 |

**Investigation runs, kept separate from the final cohort.** Single exploratory processes informed the following changes. They lack controlled thermal matching. Treat differences as evidence to investigate and repeat.

- The first 1,000-window balanced resize took 1,122.6 µs p95. Reflowing only the affected subtree brought a follow-up to 102.4 µs. Directional focus and exchange measured 1,121.6 and 1,276.3 µs before limiting their deltas, then 76.1 and 111.4 µs. In that follow-up the skewed topology case **missed** the 2 ms goal at 2,218.3 µs p95 with an 81.98 ms maximum. Resolving placement bindings once per tree reduced repeated work. The table above retains the slowest of all final trials.
- A stress resize through the bridge fell from 3,094 notifications / 2,782,208 requested B per operation to 55 / 1,250,864 after batching the membership pass and checking the independent device image in place. Every clean row is still compared.
- The three-run cohort before adding the workspace switch case (`1d02a95`) measured 20.50 µs owner resize p95 alone, 22.17 µs under load and 3.757 ms through a loaded click and full repaint. Its stress resize maximum was 2,593 µs. The second cohort above reran every case with the extended driver. The calibrated allocation counts and requested bytes for all 46 unchanged workloads matched exactly.
- With full repaint at `019c56e`, a 600 s paced run used 11.22% of one core and 17.67 ms p95. At `b2a398f` with changed regions, a separate 600 s run used 6.31% and 14.82 ms p95. Both completed 6,000 slots without a missed 100 ms deadline. The interim 60 s result of 5.30% was a short sample. Use the final measurements below for the review.

## Reproduction

Run from a checkout with the pinned tools. Allocate about 45 minutes, most of it intentional quiet time. The harness starts only fixture executables. It keeps raw counters locally, subtracts each test's initial cumulative counters and emits one aggregate record per workload and trial. Use a fresh output directory for a new run.

```sh
mkdir -p .build
python3 -B tests/bench/offline.py --run .build/offline-trials > .build/measured.jsonl
python3 -B tests/bench/offline.py --verify .build/measured.jsonl
```

The archived 247-row file has SHA-256 `68edf487dd0262a33831427ef9b72e2e48da84fa9c8dc44817dea22a9f4a72e0`. The reference collection used the same commands with quiet windows overlapping unrelated checks in other processes. Active throughput trials ran serially. The final paced run was separate from those trials. `--pack DIRECTORY` can reduce existing raw trials without running workloads. The [checker](../../../tests/bench/offline.py) verifies coverage, count and change parity with the instrumented process, latency ordering, relative task counters and terminal accounting. It makes no numerical exception or promotion decision.

## Final whole-preview windows

The preview contains the owner and agent session, platform simulation, fixture providers, command registry, rails, widgets, telemetry, inspector layout and a 2× software bitmap. During idle the clock is stopped and no painting occurs. Idle intervals start after warmup and teardown. They include the deliberate wake at the end. During active playback the test warms up for one full revocation scenario then repeats it 50 times. The timer uses absolute 100 ms slots. Frame costs cover state through drawing. Misses include wakeup delay. The 10 Hz demo does not qualify the physical display deadline.

| Paused trial | Seconds | CPU ms | CPU % of one core | Interrupt / package wakes | Estimated mW | End physical / RSS MiB |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 600.009 | 0.213 | 0.0000355 | 1 / 0 | 0.080 | 22.06 / 14.16 |
| 2 | 600.010 | 0.095 | 0.0000159 | 1 / 0 | 0.003 | 22.03 / 14.16 |
| 3 | 600.010 | 0.798 | 0.0001331 | 2 / 1 | 0.104 | 22.06 / 14.09 |

The highest interrupt rate was 0.00334/s, including the deliberate end of the wait. No backend ran in these windows. The extra interrupt in trial 3 is unattributed. This is a paused Swift model and bitmap held across a blocking wait. It measures the cost of retaining this state without scheduling turns. It cannot qualify an AppKit run loop, incremental shell consumption alongside a provider or the R1 observer CPU gate.

**Active playback.** Over 600.002 s the session delivered 6,000 of 6,000 simulated owner ticks. State through bitmap completion measured 6.064 / 14.967 / 18.732 / 30.817 ms at p50 / p95 / p99 / max. There were zero late completions against 100 ms slots and zero consecutive misses. Task CPU was 39.666 s or 6.61% of one core. The process incurred 6,000 interrupt wakeups and 501 package idle wakeups. Estimated task power was 20.69 mW. Physical footprint went from 23.63 to 22.75 MiB with a 24.84 MiB lifetime peak. End RSS was 36.09 MiB.

The 10 Hz cadence includes deliberate wakeups and paints at most one scenario at a time. The p99 already exceeds a 16.67 ms period without WindowServer. Before a live shell trial, isolate text layout, surface caching and damage costs at native cadence. Keep the 2% ordinary *observation without rendering* target separate. This playback includes rendering. The 10 independent active intervals per tier, simultaneous real vendor processes, matched whole-system power, GPU attribution, capture and remote latency are unmeasured. This is offline component and integration evidence only.

## Recheck after the window resize correction

Three additional `.build/release/halcyon-preview --benchmark` processes at `7a3140053c7f285d302d5291782dd59041f63ad3` gave worst-trial p95 of 0.088 ms for both rails, 1.087 / 3.298 ms for full 1× / 2× drawing and 3.543 ms for advance plus 2× repaint. The 2× resize click measured 3.536 ms alone and 3.666 ms with the agent held. The longest combined advance and repaint was 18.749 ms. A further 600.010 s idle check used 0.129 ms of task CPU, one interrupt wakeup, zero package wakeups and 22.14 MiB ending physical footprint. This repeats the offscreen checks after the host change. The window delegate itself is outside these measurements. These rechecks are separate from the primary cohort.

## Independent clean-checkout repeat

A fresh clone at `b61b68029234442cf89337dc7b594e11710fabb0` ran the documented `--run` command serially after the full headless suite. This build includes the AppKit resize correction. [The second cohort](repeat.jsonl) stands alone. Repacking the raw trials produced identical normalized bytes. Both 247-row files are independently validated. Each comparison uses the worst trial p95 in its own cohort. One unusually quiet or busy interval can shift a tail.

| Path | First | Repeat |
| --- | ---: | ---: |
| Owner switch with held work, µs | 21.08 | 20.04 |
| Owner resize with held work, µs | 22.12 | 22.17 |
| Revoke through owner view, µs | 69.58 | 49.75 |
| Resize click with held work through 2× bitmap, ms | 3.695 | 3.680 |
| Most expensive planner case at 30 / 150 / 1,000 windows, µs | 39.33 / 165.75 / 655.46 | 41.33 / 122.21 / 694.92 |
| Topology through readback at 30 / 150 / 1,000 windows, µs | 81.88 / 305.33 / 1,958.58 | 80.08 / 300.08 / 1,987.63 |

At 1,000 windows the balanced topology planner reached 1.439 ms p99 and 9.058 ms maximum. The stress bridge reached 2.204 ms p99 and 2.213 ms maximum. The full 2× frame maximum was 27.432 ms. All 51 measured allocation counts and byte totals matched the first cohort. There were zero stale issues and zero unresolved reservations under saturation. Preemption p99 reached 0.625 µs. The preview ended at 22.09 MiB physical after the 60 s recovery interval. After 1,000 cycles it ended at 22.61 MiB, with a stable live block count from cycle 400. The separate 100-peer process settled to 3.17 MiB.

A second 600.008 s playback delivered every owner tick with zero missed 100 ms slots. The distribution was 6.005 / 14.474 / 17.670 / 24.727 ms at p50 / p95 / p99 / max. It used 39.714 s of task CPU (6.62% of one core), 6,000 interrupt wakeups, 442 package idle wakeups and an estimated 19.74 mW. Physical peak was 24.77 MiB. Ending physical footprint and RSS were 23.77 and 36.08 MiB respectively.

The three further quiet intervals lasted 600.011 / 600.010 / 600.004 s. They used 0.144 / 0.648 / 0.087 ms of task CPU with 1 / 2 / 1 interrupt wakeups and 1 / 0 / 0 package wakeups. End physical footprint remained between 22.15 and 22.19 MiB. The repeated archive has SHA-256 `b8e140a6a760edf84372538647f172bcaa7522019a038fe6b7d35e1d34f77e64`. The same exclusions on live operation, matched power and foreground latency apply.
