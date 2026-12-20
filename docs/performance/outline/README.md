# Focus outline cost and verification

2026-12-16 Pacific · M5 MacBook Pro, 16 GiB · macOS 26.6.2 (25G83) · Apple Swift 6.3.3, SDK 26.5 · arm64, Swift 6, complete concurrency checks. [D41](../../../deltas/HAL-DELTA-0020.md) adds the feature to the existing WM. No outlining process, extra login job or continuous rendering loop. The initial signed implementation corresponds to `ce56f6ee330a5661e82349e41361f5444920f0af`.

## What changed for the owner

The WM now identifies the focused window with a two-point gradient. The [offscreen examples](../../phases/SuiteUI/README.md#focus-outline) use synthetic data. The owner confirmed the visible mark on the installed build. A separate read-only check matched all four normal-level window frames directly above the selected app in the visible stack. Subsequent checks also matched a window whose bottom edge extended one point beyond its display. The mark ended at the physical boundary. The foreground process stayed the same across each check. An empty selected slot had zero visible outline panels.

Before and after the initial signed refresh, six managed lifetimes matched. All six retained their workspace and floating flags. The selected slot, both visible slots and saved bank choices matched. Both workspace feeds returned to fresh, 56 shortcut registrations survived, and the original WM vendor was absent. Capture remained on demand. An installed media readback of a synthetic 320 × 180 MP4 produced the same PNG frame as the previous build. Excluding the decoration in live screenshots and recordings remains an owner-run check.

### Press correction

The first design cleared the mark on a held mouse button. [The first correction](../../../apps/wm-session/Reconciliation.swift) at `13c2e4b64d84e0e0ca2c0bb5690016118ae2eedf` separates inspection from selection and checks actual frame changes during drags. This still failed the owner hold test. All four panels could exist with the wrong stacking. During an opt-in manual check, 71 samples matched and 95 had ordering or geometry mismatches.

At `b9c7b89921100e49397c0981e31aedb62ffc9e43`, the WM uses an unobstructed level above ordinary windows and switches back to normal relative ordering for overlap. The [expanded two-process probe](order-press.txt) checks ten cycles of forced loss, repair, a second process lifting both windows and return to the obscured target. All 160 edge comparisons passed without a foreground change. The owner confirmed the mark stayed visible during the previously failing press. An independent check across held-button samples matched 47 eligible observations, with no missing or misplaced edge in those samples. An additional 31 lacked a stable matching foreground target. These are opportunistic samples approximately 40 ms apart across interactions. They cannot prove uninterrupted presentation over the full hold. No input contents, targets or coordinates were recorded.

All five pre-existing windows retained their home and floating state on each correction. During the second refresh the comparison also detected one arrival and a change of selected slot, so it stopped short of declaring complete equality. Both visible slots and remembered bank slots still matched. A follow-up confirmed a consistent ledger, signed writer, both bars and 56 registrations. Attribution of the coincident change is unknown.

## Drawing only

The [release probe](../../../tests/bench/Outline.swift) alternates the two built-in palettes and repaints all four production views to reusable, detached AppKit bitmaps. Ten warmups and 100 samples per size. Each [row](draw.json) stores elapsed and task CPU nanoseconds, summed bitmap stride × height in bytes, task physical footprint and RSS in bytes. Timing includes the sample calls around a forced full redraw. Use nearest-rank quantiles.

| Window points at 2× | Wall ms p50 / p95 / p99 / max | CPU ms p95 | Four bitmap MiB | Peak task physical / RSS MiB |
| --- | --- | --- | --- | --- |
| 750 × 948 | 0.615 / 0.822 / 0.881 / 0.885 | 0.819 | 0.388 | 6.954 / 27.000 |
| 1512 × 948 | 0.925 / 0.956 / 0.965 / 0.978 | 0.953 | 0.667 | 7.454 / 27.547 |
| 3840 × 2160 | 1.846 / 1.907 / 1.912 / 1.922 | 1.902 | 1.667 | 8.079 / 28.172 |

A tightly packed 1512 × 948 point RGBA image at 2× would take 22,934,016 bytes. The four bitmaps used 698,880 bytes including padding. That is 96.95% less bitmap storage than a hypothetical full canvas. This comparison cannot estimate WindowServer, GPU or total memory savings. The same process ran all three sizes. Task peaks include prior allocations. A stable outline avoids paint entirely through a no-change decision. The benchmark excludes AX, application response, submission, compositor and presentation time.

## Ordering and safety

The [initial order probe](order.txt) places a target and an overlapping foreground blocker in a disposable second process, outside every physical screen. It passes only the test target to the production strip host. Each cycle checks exact bounds, compares the relative order query with the independent visible stack, checks that the blocker remains above the entire decoration, checks foreground identity and withdraws every strip. Ten cycles, 40 exact edges, zero focus changes observed. A changed owner foreground can invalidate a run. An earlier check using the unordered all-windows inventory produced an incorrect result. The WM and probe now use a visible relative query for ordering. See the [WM contract](../../phases/WindowManager/README.md#focus-outline).

The [state checks](../../../tests/wm/Focus.swift) include 10,000 stable confirmations without resubmission and 10,000 held updates without another write. They exercise wrong identity, a reused process with a new birth, inactive windows, negative origins, clipped edges, wrong levels of overlap, stale reads, empty slots, solo, float and fullscreen. A refused or unconfirmed outline leaves the layout alone. These counts do not measure live throughput.

## Installed process cost

[Previous release](../ui-capture/desktop.jsonl) at `cbaf5d535e086252fad839e6eed3cda10417dcca` had bar `763631501ed5` and WM `a63da7806a47`. The first outline release uses bar `478b870b8cac`, WM `414f12c9b409` and on-demand Capture `eee2a1094937`. The [process sampler](../../../tests/bench/BarCost.swift) checks lifetimes and takes 241 readings per interval, separated by about 250 ms. Each line includes the running bar, WM and both supervisors on two displays. CPU is percentage of one core, with CPU of reaped children separate. Wakes are interrupt and package idle counts per second. The active session, window population, caches and interactions differ.

| One-minute interval | WM physical p50 MiB | Bar physical p50 MiB | Combined physical p50 / p95 / p99 / max MiB | Combined RSS p50 MiB | CPU direct + reaped | Wakes interrupt / package |
| --- | --- | --- | --- | --- | --- | --- |
| Previous 1 | 15.736 | 34.720 | 50.471 / 50.518 / 50.518 / 52.346 | 115.000 | 1.675 + 0.512 | 24.956 / 11.148 |
| Previous 2 | 15.689 | 34.736 | 50.424 / 50.471 / 50.471 / 50.487 | 115.062 | 1.634 + 0.505 | 24.718 / 10.823 |
| [Refresh session 1](desktop.jsonl) | 14.376 | 20.329 | 34.721 / 36.065 / 36.174 / 36.252 | 98.547 | 5.307 + 0.547 | 53.890 / 20.570 |
| Refresh session 2 | 18.314 | 20.361 | 38.659 / 38.877 / 38.893 / 38.893 | 99.500 | 3.475 + 0.507 | 76.285 / 16.624 |
| [Active 1](active.jsonl) | 18.970 | 20.376 | 38.971 / 39.815 / 40.705 / 40.705 | 100.672 | 2.931 + 0.441 | 64.645 / 13.396 |
| Active 2 | 19.454 | 19.470 | 38.955 / 39.221 / 39.549 / 40.487 | 88.781 | 2.328 + 0.421 | 63.381 / 8.655 |
| [Press fix 1](press.jsonl) | 16.892 | 20.517 | 37.440 / 39.471 / 39.674 / 40.127 | 95.703 | 2.548 + 0.548 | 53.429 / 9.434 |
| Press fix 2 | 17.329 | 22.954 | 40.299 / 42.127 / 42.127 / 42.158 | 101.406 | 3.941 + 0.530 | 80.530 / 7.627 |

The refresh pair spans an empty slot and first use. The active pair started and ended with a verified visible outline. Sampled confirmations rose from 23 to 86, with zero holds. The owner also navigated and closed windows. Confirmations count verified submissions. They cannot identify individual actions or measure how many displays presented a frame.

The press fix pair used signed WM `154f6d71842c` with the same bar and Capture builds. It started and ended with four elevated edges independently matched. Reported confirmations rose from 42 to 76, with zero holds. The temporary readback probe was outside the process cohort and finished early in the first interval.

**Interpretation.** The WM cohort rose by about 3–4 MiB in the first active pair and 1–2 MiB with the press fix compared with the earlier release. CPU and interrupt wakeups also rose. The bar fell to about 20 MiB after a restart, close to the older 20.91 MiB control. Session age and prior presentations remain confounders for the earlier 14 MiB increase. Do not attribute a suite memory saving to outlining. A matched comparison would need the same interaction trace, window set and cache state with decoration off and on.

The [G0.T proposals](../../phases/G0.T/budgets.md) remain unchanged. No observed combined sample reached 64 MiB. The shell-only incremental threshold, paused-telemetry idle wakeups, power, Energy Impact, native refresh deadlines and key-to-visible latency are unqualified. No pixels, titles, process identifiers, interaction histories or raw telemetry from the owner's apps are in this archive.

## Reproduce

From a clean checkout, verify the published control and aggregates before running new measurements. The verifier checks file digests, shapes, sample counts, quantiles and component arithmetic. A passing check establishes archive integrity only.

```sh
python3 -B tests/outline_cost.py
python3 -B tests/suite_cost.py --verify
tools/verify-ui.sh
tools/verify-activity.sh
tools/verify-capture.sh
tools/verify-bar.sh
tools/verify-wm.sh
tools/verify-shadow.sh
out="$(mktemp -d)"
tools/profile-outline.sh --draw > "$out/draw.json"
```

For an explicit compositor test in a logged-in session, use `tools/profile-outline.sh --check-order`. It cannot accept arbitrary window IDs. For a separate process-cost pair use `tools/profile-desktop.sh --live` with the installed bar and WM already running. Both require a local Mac session. Neither runs during headless verification. The latter only reads task counters and health. Keep fresh results outside the checkout.
