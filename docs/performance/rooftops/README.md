# Rooftops measurements · 2026-12-16 Pacific

[Native controls](../../design/rooftops/README.md) · [Recompute](../../../tests/rooftops_cost.py) · [Recorded data digests](data.sha256)

The reference system was Apple M5 with 16 GiB, macOS 26.6.2, Apple Swift 6.3.3 and SDK 26.5. Use optimized SwiftPM builds. The control was `7d2a77f26015564e4d9f06007afeeac5a29950a7`. The final panel workload used `be2ed3aa0eae17296cc0706686125c94b528b4cf`. Signed refresh `969c8ed18b2c72dc944673671c1f9e203adb1184` kept that bar and UI code and moved saved-file dragging into the Capture host. The later preview contrast change only affects simulator and shadow builds.

## Detached panels

[Samples](panels.jsonl) contain three fresh process pairs, alternating execution order before / Rooftops, Rooftops / before, before / Rooftops. No real process list, clipboard, window or captured screen enters this test.

| Full Activity redraw | Median | p95 | p99 | Max | CPU p95 | Peak footprint |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Before | 2.111 ms | 2.547 ms | 2.986 ms | 3.189 ms | 2.620 ms | 14.64 MiB |
| Rooftops | 3.553 ms | 3.813 ms | 3.959 ms | 4.077 ms | 3.929 ms | 21.61 MiB |

[Activity benchmark](../../../tests/desktop-ui/Cost.swift) forces six rows through a complete Mocha ↔ Storm change and software bitmap repaint, discards six warmups, then retains 100 samples per run. Nearest ranks pool 300 samples per build. Each sample stores elapsed ns, time through apply and layout in ns, CPU ns, task energy nJ, physical and resident bytes, then interrupts. Footprint includes the fixture process, its feed and the native caches.

The [first development pass](initial-paint.jsonl) kept just the 100 elapsed ns per run. Its three p95 values were 4.450, 4.415 and 4.439 ms. Expanding the dot tile did not improve the result. Rasterizing the corner illustration at its final 2× size and applying opacity once reduced repaint cost. The first pass was an uncommitted intermediate observation. The paired comparison with the prior release still shows **1.266 ms additional p95 draw time**.

| RAM inspector | Scroll p95 / worst | Changed p95 / worst | Repeated p95 / worst | Peak footprint | CPU for 10 opens |
| --- | ---: | ---: | ---: | ---: | ---: |
| Before | 5.111 / 9.190 ms | 3.304 / 3.744 ms | 2.222 / 3.025 ms | 18.99 MiB | 1.103 s |
| Rooftops | 6.945 / 21.257 ms | 4.670 / 5.403 ms | 3.690 / 7.283 ms | 24.61 MiB | 1.652 s |

[Memory workload](../../../tests/bar/MemoryCost.swift) opens and releases 10 detached panels per run with 600 synthetic rows. Each operation has 120 samples per run. The table reports the median of three run p95s and the worst observation across all three. CPU is the median across runs. The long scroll warrants attention. The next optimization to test is panel damage during scrolling. These forced whole-panel renders cannot determine display cadence, visible lag, idle usage or actual controller-to-display latency.

## Running bar on two displays

| Active set | Physical MiB | RSS MiB | Direct CPU | Reaped CPU | Together | Interrupts/s | Package idle wakeups/s |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| [Before](before.jsonl) · Mocha | 34.91 / 34.95 / 36.49 | 58.27 | 0.407 / 0.425 | 0.503 / 0.570 | 0.893 / 0.976 | 2.411 / 2.567 | 0.411 / 0.527 |
| [Rooftops](rooftops.jsonl) · Storm | 20.59 / 20.66 / 21.38 | 50.54 | 0.406 / 0.482 | 0.420 / 0.566 | 0.830 / 0.925 | 2.340 / 2.488 | 0.089 / 0.674 |

Each run used `tools/profile-bar.sh --live` on the same Mac, with one built-in and one external rail, the existing bar and its guardian. Each of ten consecutive intervals lasted at least 60 seconds with 241 observations. Physical memory gives the median interval p50, median interval p95 and maximum. RSS gives the median interval p50. Rates give median and maximum. CPU uses percent of one core. The combined CPU median is computed on aligned intervals. Neither process pair exceeded 64 MiB combined. At both ends of both runs, two rails and two banks were current, the activity feed was live and the control failure count was zero.

**Do not attribute the lower footprint to the design.** The first run began 7,312 seconds into a session that had already used the RAM inspector. The second began 20 seconds after a signed refresh and never opened the inspector. The palette changed, and background building and qualification overlapped the sample. These are observations of the two installed versions, with no claim about equivalent cache warmth, system energy or the WM. The forced panel tests above show a measurable cost when a panel opens.

## Reproduce

Run the two fixture binaries from each revision. Keep their JSON output in a private scratch directory. On the current checkout the last command verifies the archive.

```sh
tools/build.sh release halcyon-ui-check
tools/build.sh release halcyon-bar-check
.build/release/halcyon-ui-check benchmark
.build/release/halcyon-bar-check --memory-workload
python3 -B tests/rooftops_cost.py
```

The [live sampler](../../../tools/profile-bar.sh) is separate. Only use it with an already running bar. Keep stderr local and validate its aggregate stdout with `python3 -B tests/bar_performance.py path-to-aggregate.jsonl`. The [archive check](../../../tests/rooftops_cost.py) verifies recorded data and workload shape. Earlier numerical gates, including both R1 misses, remain unchanged.
