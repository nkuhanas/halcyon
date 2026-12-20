# Rapid window transfers and new arrivals

**17 December 2026 Pacific** · Apple M5, 16 GiB, macOS 26.6.2, two displays at different scales. Swift 6.3.3 in Swift 6 mode with complete concurrency checking, SwiftPM release, macOS 26.5 SDK.

[Behavior and reproduction](../../../deltas/HAL-DELTA-0029.md) · [Build identifiers and workloads](sources.json) · [Original budgets](../../phases/G0.T/budgets.md)

## What the owner saw

The first fix preserved a send before the destination key. The rail still went stale when a full-height window crossed to a shorter display. Two instrumented repeats on `16d9bc6` showed a successful send, a correctly resized tile at the wrong top edge, then a lost WM connection. This was reproducible without a fast second key. A two-point error survived the shrink and did not pass the final geometry check.

After `a29ad4e`, the owner repeated the send from 12 and selected occupied 4. A temporary local comparison of frame positions and workspace assignments observed the same initial inset. The tile then aligned at the 34-point rail. Both tiles occupied adjacent halves and survived leaving and returning. The owner confirmed the rail stayed connected. The comparison stopped before the cost sample. No screenshots, titles, key records, identifiers or actual window coordinates are archived.

## Signed operations

[Aggregate receipt](interaction.json) · 20 selections received and verified, none superseded, coalesced, deferred or withheld. Eight pointer transfers matched, none unconfirmed or withheld. Both banks were fresh with no reconnects, missing assignments, holds or failed checkpoint in the sample. This includes more interactions than the single reproduction.

| From the WM handler | Count | Median | p95 | Maximum |
| --- | ---: | ---: | ---: | ---: |
| Start of serial handling | 24 | 1.19 ms | 5.36 ms | 5.89 ms |
| First placement submission boundary | 23 | 14.55 ms | 19.43 ms | 21.16 ms |
| Verified commit | 24 | 47.57 ms | 120.38 ms | 121.89 ms |

[Timing](../../../apps/wm-session/Statistics.swift) covers successful owner transactions. It includes edits as well as selections. One needed no write. No samples were omitted. Submission is measured just before entering the frame port, after planning and the initial reads, before the native setter and response. The commit sample precedes focus and presentation. The p95 is **over the 5 ms submission target**. The handler queue also exceeds 1 ms p95 and includes wait behind previous work. This workload does not isolate admission. The small mixed sample has no physical input timestamp, presentation timestamp, useful p99 or matched pre-fix latency control.

An earlier intermediate worker recorded one unticketed placement at **130.17 ms** from the first usable server observation to commit. The owner confirmed the window-opening checks worked. That timing cannot be assigned to a particular app or used as a distribution. The private number fallback and background adoption are covered by isolated tests. This live sample did not exercise them.

## Resident tasks

[Before](before.jsonl) and [after](after.jsonl) each have two consecutive intervals with 241 samples at 250 ms spacing. Values below are the means of interval medians for physical footprint and RSS and the means of interval rates. Combined memory comes from pointwise cross-process totals. CPU is a percentage of one core. Reaped children are separate. The measurement includes WM and bar supervisors and workers plus Input. It excludes the rest of the system, WindowServer, managed applications, and energy usage.

| Component, before → after | Footprint MiB | RSS MiB | CPU % | Reaped CPU % | Interrupt wakes/s | Package idle wakes/s |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| WM | 20.63 → 19.22 | 50.26 → 51.49 | 1.504 → 1.295 | 0 → 0 | 34.22 → 26.49 | 2.15 → 3.64 |
| Bar | 44.95 → 21.75 | 59.22 → 49.59 | 0.301 → 0.428 | 0.485 → 0.492 | 2.59 → 2.28 | 0.08 → 0.51 |
| Input | 9.06 → 9.06 | 18.20 → 17.76 | 0.005 → 0.001 | 0 → 0 | 0.04 → 0.01 | 0 → 0 |
| Combined | 74.62 → 50.03 | 127.63 → 118.85 | 1.810 → 1.725 | 0.485 → 0.492 | 36.86 → 28.78 | 2.23 → 4.15 |

The WM's peak sampled footprint went from 21.69 to 19.47 MiB. The bar accounted for most of the footprint difference. The earlier processes had been running longer, with eight homes at the initial check and ten at the final one. User activity varied. Bar CPU, WM RSS and package idle wakes increased. This comparison cannot isolate a code-level improvement or establish steady-state savings. A separate intermediate collection failed its continuity check and was discarded. No vendor was restarted.

## Offline measurements and verification

From a clean checkout of `a29ad4e22db74cbdee4897acee4ce2c5255858e8`, the release synthetic workload ran 5,000 switches per size. With 30 windows the p95 plan took 43.17 µs and the synthetic transaction including verification took 69.17 µs. With 96 windows these were 98.13 and 168.25 µs. The ordinary synthetic plan meets 500 µs. This excludes AX, app response, UI work and the live observer. The two historical R1 strict misses remain open.

Run from the repository root for the archive, WM regression suite and bar checks. The archive check validates the samples and reports the measured submission miss separately.

```sh
python3 -B tests/arrivals_cost.py
tools/verify-wm.sh
tools/verify-bar.sh
```

For a **new** cost comparison on an already running native desktop, use `tools/profile-desktop.sh --live --input` once per build during comparable activity. Keep only complete aggregate intervals. For a functional check use disposable windows on both displays, send one to an occupied workspace on the shorter display and immediately select it. Check both frames, return after switching away, then compare the reconnect count and fresh banks with the starting readings. Use only numeric fields from `tools/wm.sh status --json` and `tools/bar.sh status --json` for public summaries.
