# Halcyon Input · 2026-12-16 Pacific

[Device controls](../../../profiles/README.md#mouse-and-trackpad) · [Source and commands](sources.json) · [Decision](../../../deltas/HAL-DELTA-0026.md)

On this Apple M5 with 16 GiB, the two trackpad-only runs differed by **20.98 MiB of physical footprint** for the pointer process. The first signed Halcyon build used **72.2% less**. RSS increased by 2.34 MiB in that comparison. The later release with one USB mouse attached used 8.13 MiB physical. No attached-mouse baseline was collected for the predecessor.

## Live measurement

Each line summarizes **two separate one-minute intervals**. Memory is the mean of the two per-interval p50 values in MiB. Rates are the means of the two rates, including CPU in percent of a single core. Raw aggregate files keep p50, p95, p99, max, duration, threshold counts and both kinds of wakeups. The CPU columns separate the measured processes from children reaped during that interval.

| Workload | Physical | RSS | CPU | Child CPU | Interrupt wakes/s | Package idle wakes/s |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| [LinearMouse 0.13.0](linearmouse.jsonl) · trackpad only | 29.063 | 28.102 | 0.0845 | 0 | 0.6157 | 0.1888 |
| [Input during migration](trackpad.jsonl) · trackpad only | 8.079 | 30.438 | 0.0000 | 0 | 0 | 0 |
| [Input release](receiver.jsonl) · trackpad and USB mouse | 8.126 | 27.609 | 0.0084 | 0 | 0.0165 | 0.0082 |
| Entire cohort before | 94.191 | 146.703 | 1.6877 | 0.5237 | 26.2463 | 11.9534 |
| Entire cohort during migration | 42.886 | 140.086 | 3.4343 | 0.4696 | 32.2054 | 2.6537 |
| Entire cohort with receiver | 48.706 | 130.062 | 3.0080 | 0.5120 | 61.2984 | 9.4235 |

The intermediate trackpad-only build predates the independent driver check. Its signed image prefix identifies the run. There is no standalone source commit for that build. Zero means no increment was measured over those intervals. No wheel filter was needed without a matching mouse. On the later build the driver matched the configured acceleration for the built-in trackpad and USB mouse, and the configured mouse resolution. The owner confirmed scroll direction in an ordinary application. The running filter reported 19 reversals at the first check and 81 at a later check, with zero interruptions. These are cumulative counts at refresh, not an input trace or a timed throughput test. The other receiver, Bluetooth and a physical sleep/wake cycle were not exercised.

The five processes were both bar processes, both WM processes and exactly one pointer process. The collector checks process birth across 241 samples at 250 ms spacing, the owner/child relationships and the cohort at both ends. It sums simultaneous footprint and RSS **before** taking quantiles. RSS can count shared pages more than once. The comparison excludes WindowServer, other apps, Settings and Capture, which run on demand. It cannot isolate kernel work, GPU cost, unreaped children, power or battery life.

**Whole-desktop CPU went up in these intervals.** Mean WM CPU rose from 1.14% to 3.06% and 2.50% respectively. It ranged from 1.48% to 3.51% across the two connected intervals alone. One local stack sample during the higher-cost empty-workspace observation included repeated focus reconciliation and empty receiver activation. Owner activity, WM and bar builds, foreground state and process age changed. The bar also started with a smaller footprint after its restart. Compare the pointer component separately. These runs cannot establish a causal desktop speedup or a stable WM regression. Additional qualification should hold the selected slot, foreground state and actual pointer workload constant.

## Offline wheel path

The optimized production transformation sees a reusable, unposted Quartz scroll event, known or unknown sender, two allowed identifiers and a nonzero horizontal axis. Each process warms 1,000 transformations, then records 500 batches of 100, 80% matches. All three runs verified 40,000 inversions out of 50,000 and original axis values after the even reversals. Batching limits timer quantization. [Raw batch statistics](wheel.jsonl) are nanoseconds per **100 events**.

| Process | p50 | p95 | p99 | Maximum |
| --- | ---: | ---: | ---: | ---: |
| 1 | 3,333 | 3,458 | 3,459 | 10,333 |
| 2 | 2,833 | 2,875 | 2,958 | 10,625 |
| 3 | 2,292 | 2,458 | 2,459 | 12,208 |

These exclude HID sender lookup, tap delivery, hardware, app handling and visible response. No end-to-end or predecessor latency result follows. The original [G0.T budgets](../../phases/G0.T/budgets.md) remain in force for their own workloads.

## Reproduction

```sh
python3 -B tests/input_cost.py
tools/verify-input.sh
# On an already-running native desktop only
tools/profile-desktop.sh --live --input
```

The archive checker verifies file digests, exact workload sizes, time windows, quantile order, cohort membership and additive rate accounting. It does not launch apps or grade targets. The `--linearmouse` collector was removed on 2026-12-18. The [last revision with it](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/bench/desktop.py) recorded the before rows.
