# In-house replacements and their cost

[Use the bar](../phases/IndependentBar/README.md) · [Sources and workloads](bar/sources.json) · [Recompute these comparisons](../../tests/bar_performance.py) · [Original targets](../phases/G0.T/budgets.md)

When Halcyon takes over a function, keep the predecessor's measured cost. Compare the same job on the same hardware. Include residual helpers and document excluded work, features lost or gained, regressions and recovery. Record a new version separately when the workload changes. Never check in process lists, titles, identifiers, commands from the owner's session or screenshots.

## Power, Clipboard and System · 2026-12-17 Pacific

[Matched measurements and caveats](services/README.md) · [Verifier](../../tests/services_cost.py)

The retired display job used 2.047 MiB. Whole desktop physical footprint averaged 65.57 MiB before and 51.24 MiB just after the updates with sleep prevention active. The difference includes process restarts. Summed RSS increased. In 40 paired private-board runs the median time to publish eight file URLs fell from 150.9 to 8.1 ms. Login execution and the live clipboard path were outside that workload.

## Native keyboard · 2026-12-17 Pacific

[Measurements, workload and reproduction](keyboard/README.md) · [Verifier](../../tests/keyboard_cost.py)

The pointer service plus Karabiner login pair used 74.16 MiB. Halcyon Input with its mapping guardian used 14.67 MiB. The measured WM, bar and input group went from 114.40 to 57.79 MiB while package idle wakes rose from 3.80 to 4.85/s. Separately, all three protected vendor services disappeared. The refreshed keyboard recorded 48 direct WM admissions at 1.14 ms median and 3.65 ms p95. These intervals measure the trip to WM intake and back. Physical key latency and visible effects require separate evidence.

## Cross-display sends and new windows · 2026-12-17 Pacific

[Measurements, workloads and limits](arrivals/README.md) · [Recompute](../../tests/arrivals_cost.py)

The owner repeated the formerly failing transfer with no rail interruption. At the sampled checkpoint the WM had verified 20 selections without reconnecting. WM footprint averaged 19.22 MiB across two interval medians, down from 20.63 MiB. Package idle wakes increased. Mixed live placement submission took 19.43 ms p95, above the 5 ms aspiration. Different session ages and workloads prevent attributing resource differences to this fix.

## Files and Yazi · 2026-12-16 and 17 Pacific

[Terminal and desktop measurements](files/README.md) · [Recompute](../../tests/files_cost.py)

In 24 alternating pairs, the signed theme entry added 13.52 ms at the median and used 752 KiB less physical footprint at the median paired sample. No persistent Files process remains. A separate signed workspace test took 50.20 ms to reuse the current folder and 63.12 ms to open a different one in a new tab. Finder still receives some system opens.

## Input and Settings · 2026-12-16 Pacific

[Pointer and desktop comparison](input/README.md) · [Recompute](../../tests/input_cost.py)

With the trackpad alone, mean per-interval median physical footprint dropped from 29.06 MiB for LinearMouse to 8.08 MiB for the first signed Input build. The release with a USB receiver connected measured 8.13 MiB. Whole-cohort CPU increased across those observations and varied with the WM workload. Settings runs on demand.

## Workspace recovery · 2026-12-16 Pacific

[Recovery evidence and paired measurements](wm/reconnect.md) cover two interrupted display configurations and a signed WM refresh. The earlier synthetic reconnect retained two of five assignments. The fix retained all five across 40 intervening edits. At 30 windows the median trial p95 for a synthetic switch stayed near 72 µs. At 96 windows the pooled p95 increased from 168.3 to 189.3 µs. No physical disconnect was induced.

## Rooftops and Capture controls · 2026-12-16 Pacific

[Measurements and caveats](rooftops/README.md) · [Recompute](../../tests/rooftops_cost.py) · [Native examples](../design/rooftops/README.md)

Full detached Activity repaint rose from 2.547 to 3.813 ms p95. Scroll p95 in the synthetic RAM list rose from 5.111 to 6.945 ms. On two displays the refreshed Storm bar and guardian measured 20.59 MiB median physical footprint and 0.830% of one core including reaped helpers. The earlier Mocha run measured 34.91 MiB and 0.893%. Different session ages and panel histories prevent a causal memory comparison.

## Selection, stream and close focus · 2026-12-16 Pacific

[Recompute the samples](../../tests/navigation_cost.py) · [Signed outcomes, costs and interruption](navigation/README.md)

A settled repeat used zero frame reads and took 0.500 µs p95 in the final paired fixture. The equivalent full transaction took two synthetic reads and 11.042 µs p95. The two sets of five live closes had median missing-to-reflow times of 45.85 and 53.58 ms. The final active WM and bar samples used about 46.5 MiB median physical memory. A worker change invalidated one earlier attempt.

## Focus outline · 2026-12-16 Pacific

[Workloads, archive and costs](outline/README.md) · [Recompute](../../tests/outline_cost.py) · [Owner switch](../phases/SuiteUI/README.md#focus-outline)

Four passive strips use 0.667 MiB of detached bitmap storage at 1512 × 948 points and 2×. A forced full repaint took 0.956 ms p95. The signed press fix passed the owner's hold check after the initial normal-level solution failed it. The combined WM and bar had median physical footprints of 37.44 and 40.30 MiB in two active intervals. CPU and wakeups rose over the quieter control. Session and interaction differences prevent attribution to the outline alone.

## UI, activity and on-demand capture · 2026-12-16 Pacific

[Measurements, raw samples and commands](ui-capture/README.md) cover 1 and 24 UI projections, a full AppKit redraw, synthetic PNG delivery, a paired native and former FFmpeg GIF export, and the live WM plus bar before and after the update. Recompute with `python3 -B tests/suite_cost.py --verify`.

## One native writer and a shared profile · 2026-12-16 Pacific

[Version-by-version costs](wm/cutover/README.md) · [Aggregate verifier](../../tests/wm_cutover.py) · [Native operation and repairs](../phases/WindowManager/README.md)

The former six standby processes consumed about 39.4 MiB median on two displays. They have left the active process graph. On one quiet display the four native bar and WM processes together used 31.31–31.36 MiB median, 1.161–1.168% of one core and another 0.492–0.606% in reaped children. A previous native-only interval peaked at 88.16 MiB. Interrupt wakeups remain an optimization target. Compare display count and activity before interpreting a difference.

The old pinned helper route and a Swift transaction with simulated readback were measured without starting the former WM. Those results establish a reduction in routing cost. The ledger keeps live layout verification and final visible presentation separate.

## Native login WM · 2026-12-15 Pacific

[Resident record and checks](wm/resident/README.md) · [D32](../../deltas/HAL-DELTA-0011.md) · [Owner controls](../phases/WindowManager/README.md)

Two one-minute samples on the M5 with two displays placed the WM and guardian at 23.63–23.64 MiB median physical footprint. The combined native bar and WM used 43.17–43.24 MiB. Compatibility processes still added about 39.4 MiB. The later automatic return followed a frame mismatch during placement. Keep this unsuccessful session in the series. Direct switch costs, mixed live costs and synthetic planner timings have separate denominators.

## Timed window manager · 2026-12-15

[Measurements, workloads and limitations](wm/README.md) · [D31](../../deltas/HAL-DELTA-0010.md) · [Earlier timed proof](../phases/WindowManager/README.md#earlier-d31-timed-proof-on-the-mac)

One supervised changeover completed 13 layouts and verified 22 real window-frame changes in a disposable application. The handoff including automatic return took 3.576 seconds. Median physical footprint during motion was 18.45 MiB for the guardian and writer, with another 5.25 MiB for two compatibility subscriptions. The incumbent was paused and still resident. Comparing an active exercise with ordinary use would overstate any savings. Keep sustained measurements and broad application qualification open.

For 200 requests with desktop effects replaced, the old shell helper's median was **40.211 ms**. The persistent Swift transaction including synthetic readback had a **0.060 ms** median. The live 13-operation exercise had a **30.981 ms** median through real AX and CG readback. The workloads differ. Do not subtract these values to claim a visible speedup. Run `python3 -B tests/wm_performance.py` to check the aggregate record.

## Status bar · 2026-12-15

**The largest savings came from retiring the hidden service and its helpers.** With two visible rails, the median physical footprint of the measured bar processes went from **58.03 to 21.83 MiB** (62.4% lower) at cutover. Median CPU including reaped children went from **17.565% to 1.098% of one core** (93.8% lower). Direct CPU alone fell from 0.724% to 0.608%. Resident size rose from 56.21 to 58.58 MiB and package idle wakeups rose from 0.255 to 0.395/s. These are observations of a running desktop.

The release that includes RAM controls, row reuse and Poimandres Storm measured **31.67 MiB** and **1.061%** with some inspector use. Physical footprint exceeded the 64 MiB steady reference in 12 of 2,410 samples, all within one interval. Peak **80.24 MiB**. Treat this as an open transient cost. The previous RAM version reached 94.22 MiB. The two runs had different activity, so attributing the difference to palette or table changes would be unsound.

**Warm repeat.** A second ten-minute window on the same Storm processes included 15 additional RAM scans. It measured **32.53 MiB** median, **47.11 MiB** peak and **0.997%** median CPU with reaped helpers. No samples exceeded 64 MiB. The highest interval reached 6.951% CPU and 43.551 interrupt wakeups/s. The lower memory peak does not resolve the earlier excursion. This is an active workload.

| Step | What changed | Evidence |
| --- | --- | --- |
| [D26 · five meters](../phases/Meters/README.md) | Grouped existing visible updates into one callback | Nominal 76 → 30 invocations per visible minute excluding events. 29 callbacks completed in one trial. CPU readout versus independent per-core deltas differed by 0.42 percentage points at p95 in each of two checks. No measured CPU savings claim. |
| [D27 · complete rail](../phases/Bar/qualification.md#correcting-the-memory-result) | Replaced AppKit drawing with a fixed bitmap and immutable layer contents | The two Halcyon processes alone went from 62.86 to 19.75 MiB median, 311 to zero samples above 64 MiB in two runs of 721 reads. Direct CPU rose from 0.292% to 0.381%, reaped CPU from 0.421% to 0.569%. Both runs excluded the still-running hidden bar. |
| D28 · independent login bar | Replaced the hidden publisher and sleep callback | [dual](bar/dual.jsonl) includes the D27 native pair plus SketchyBar 2.24.0. [solo](bar/solo.jsonl) includes the independent renderer and supervisor. Both displayed ten readings on two real panels. |
| D29 · memory inspector | Added on-demand process sampling and local controls | [ram](bar/ram.jsonl) recorded 13 panel scans during measurement. [Offscreen replay](README.md#memory-inspector) isolates table performance. |
| D30 · selectable themes | Kept optimized rows and added theme selection to the clock | [storm](bar/storm.jsonl) recorded six panel scans. No automatic switching during measurement. |
| D30 · warm repeat | Same running release after the initial sample | [warm](bar/warm.jsonl) used the [reproduction script](../../tools/profile-bar.sh). The panel scan counter rose from 6 to 21. |

### Process measurements

Apple M5 with 16 GiB, macOS 26.6.2, one built-in 2× display and one 1× external display. Swift 6.3.3 release builds, SDK 26.5. Ten consecutive windows per run, 241 readings per window with 250 ms requested spacing. Total measured times were 607.56, 607.15, 607.73, 609.20 and 609.86 seconds respectively. The dual run started warm. The next three runs started shortly after switching. The final run started about twelve minutes into the Storm session. Telemetry stayed active. Normal desktop activity and concurrent builds varied.

- **Footprint** gives median of per-window p50, median of p95, then absolute max in MiB. RSS is the median of window p50 resident sizes. **Over / run** gives samples above 64 MiB and longest consecutive run within one window. The [sampler](../../tests/bench/BarCost.swift) sums simultaneous samples before ranking.
- **Rates** give median / highest interval rate. Shorter spikes may be larger. CPU percentages use one core and the Mach timebase. Together adds direct process CPU and CPU charged for children reaped during that interval before taking the median. Interrupt and package idle wakeups count the named processes only.
- Birth checks reject PID replacement. Each window uses deltas from `proc_pid_rusage` v6. A separate check with 30 disposable children gave 86.62 ms from `wait4` versus 86.79 ms from scaled child counters. Reaping can attribute earlier work to a later interval.

| Active set | Footprint MiB | RSS MiB | Over / run | Direct % | Reaped % | Together % | Interrupt/s | Package idle/s |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| dual · native pair | 23.28 / 23.33 / 25.19 | 44.80 | 0 / 0 | 0.447 / 0.502 | 0.581 / 0.721 | 1.004 / 1.196 | 4.347 / 4.776 | 0.156 / 0.461 |
| dual · hidden bar | 34.77 / 34.81 / 34.83 | 11.41 | 0 / 0 | 0.281 / 0.396 | 16.300 / 18.202 | 16.562 / 18.492 | 3.035 / 4.166 | 0.099 / 0.379 |
| dual | 58.03 / 58.10 / 59.97 | 56.21 | 0 / 0 | 0.724 / 0.870 | 16.884 / 18.866 | 17.565 / 19.658 | 7.415 / 8.595 | 0.255 / 0.840 |
| solo | 21.83 / 21.86 / 23.66 | 58.58 | 0 / 0 | 0.608 / 1.348 | 0.490 / 0.601 | 1.098 / 1.789 | 3.377 / 9.223 | 0.395 / 1.350 |
| ram | 40.02 / 40.27 / 94.22 | 76.54 | 18 / 10 | 0.554 / 5.648 | 0.486 / 0.533 | 1.044 / 6.181 | 3.134 / 25.383 | 0.403 / 1.136 |
| storm | 31.67 / 32.84 / 80.24 | 51.88 | 12 / 12 | 0.566 / 3.803 | 0.457 / 0.666 | 1.061 / 4.288 | 3.495 / 19.534 | 0.033 / 3.450 |
| warm | 32.53 / 32.56 / 47.11 | 50.11 | 0 / 0 | 0.538 / 6.475 | 0.438 / 0.543 | 0.997 / 6.951 | 3.387 / 43.551 | 0.090 / 4.538 |

The separate watcher, its changed output filter, AeroSpace, application services, WindowServer, uncharged descendants and the sampling tool are outside these numbers. Memory excludes transient helper processes and RSS can double-count shared pages. This comparison measures the cost of running the two bars together versus Halcyon alone. It cannot isolate whole-machine energy, establish the cost of SketchyBar as the only bar, or qualify the paused-telemetry idle budget.

The [start and end counters](bar/sources.json) also capture what the renderer reported. These lag independent sampling and measure two different stages. p95 covers the most recent 128 timings. Maxima include earlier work and startup within the same process. A frame can be submitted later than either measurement.

| At end of run | Scene commit p95 / max, ms | Rail draw p95 / max, ms | Keep-awake checks / attempted repairs |
| --- | ---: | ---: | ---: |
| dual | 0.335 / 21.715 | 2.047 / 5.145 | Previous bar |
| solo | 0.341 / 31.915 | 1.828 / 4.403 | 124 / 0 |
| ram | 0.326 / 23.467 | 1.588 / 4.201 | 125 / 0 |
| storm | 0.558 / 20.274 | 1.721 / 6.665 | 122 / 0 |
| warm | 0.424 / 20.274 | 1.914 / 6.665 | 266 / 0, cumulative |

### Memory inspector

The controlled change was to reuse visible AppKit cells, avoid redundant rebinding and limit speculative preparation to one look-ahead row. [The same workload](../../tests/bar/MemoryCost.swift) ran in three release processes per revision. Each process opened and released ten private panels with 600 synthetic rows. There were 120 scroll, 120 changed-data and 120 repeated-data samples per process. Every sample includes layout and full offscreen drawing. The check requires the expected target to be visible and no panel retained after dismissal.

Times are median p50 / p95 / p99 across runs, then the highest maximum in milliseconds. CPU and warm/end footprint use run medians. Peak is the highest post-paint sample. This measures the AppKit table without real icons, process discovery, visible windows or physical input.

| Table | Changed ms | Repeated ms | Scroll ms | CPU s | Peak MiB | Warm / end MiB |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| previous | 9.27 / 10.08 / 10.60 / 62.16 | 9.22 / 9.90 / 10.60 / 22.83 | 5.75 / 6.30 / 9.88 / 13.66 | 3.313 | 37.31 | 27.59 / 27.80 |
| after | 2.24 / 3.33 / 3.63 / 4.14 | 2.17 / 2.34 / 2.47 / 2.64 | 3.90 / 5.15 / 5.58 / 10.61 | 1.119 | 17.91 | 13.55 / 13.75 |
| storm | 2.35 / 3.69 / 3.83 / 4.65 | 2.25 / 2.39 / 2.64 / 8.62 | 4.16 / 5.47 / 6.83 / 21.45 | 1.179 | 18.99 | 13.56 / 13.78 |

The [previous table](bar/ui-previous.jsonl) versus [row reuse](bar/ui-after.jsonl) comparison gave **67.0% lower p95 for changed data and 66.2% less CPU**. The [Storm run](bar/ui-storm.jsonl) was slower than the first optimized run, including one 21.45 ms scroll. No display deadline, visible input latency or compositor claim follows from software painting.

A separate [read-only test](../../tests/bar/Processes.swift) exercised 100 process enumerations per release with no action tickets. Scan latency includes discovery, filtering and ranking. Total process CPU also includes validation. Unavailable rows can include access restrictions and process churn.

| Run | Readable / unavailable rows | Scan p50 / p95 / p99 / max, ms | CPU per 100 scans, ms |
| --- | --- | --- | ---: |
| [ram](bar/ram-scans.json) | 457–462 / 200–203 | 1.451 / 3.748 / 4.657 / 5.382 | 178.705 |
| [storm](bar/storm-scans.json) | 439 / 200 | 1.334 / 1.429 / 2.020 / 2.200 | 139.522 |

### Repeat

```sh
python3 -B tests/bar_performance.py       # verify archive and recompute tables offline
tools/verify-bar.sh                       # offline tests including both sanitizers
for trial in 1 2 3; do
    .build/release/halcyon-bar-check --memory-workload
done
```

Only on an already running, authorized local bar, use the separate read-only commands below. The sampling wrapper writes aggregate intervals to stdout after verifying the process set and writes status to stderr. It never starts a missing bar.

```sh
tools/profile-bar.sh --live > .build/bar-windows.jsonl
python3 -B tests/bar_performance.py .build/bar-windows.jsonl
.build/release/halcyon-bar-check --live-memory-cost
```

[Archive checksums](bar/SHA256SUMS) cover workload metadata and aggregate results. Integrity and numerical qualification are distinct. Keep the original [R1 evidence](../phases/R1/05-verification-evidence.md), [R1 review](../phases/R1-review/qualification.md), [offline desktop](../phases/Offline/performance.md) and [shadow](../phases/Shadow/performance.md) results separate. Sustained footprint with active use, native cadence, repeated idle runs with telemetry paused, display changes and full provider cost remain open.
