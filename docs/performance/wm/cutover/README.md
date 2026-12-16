# After the native cutover

2026-12-16 Pacific · Apple M5 · 16 GiB · macOS 26.6.2 · Apple Swift 6.3.3 · SwiftPM release · Swift 6 complete strict concurrency · SDK 26.5

The resident path is one guardian, one WM writer, one bar supervisor and one renderer. A verified local page supplies both banks. The prior desktop also retained six compatibility processes, including a paused WM. [D35](../../../deltas/HAL-DELTA-0014.md) removed that second group, previously 39.46 / 39.44 MiB median physical footprint over [two minutes](../resident/README.md). The earlier [close failure](../resident/unconfirmed-close.json) remains archived. No part of the new measurement started the old manager.

## What a user actually waited for

[Live aggregate receipts](layouts.json) from the installed native app. Each row covers one session up to the sample. Times in ms from local command receipt through independent AX and WindowServer frame verification. A placement can verify without moving anything. Queue p95 includes previously scheduled work. Submission p95 covers only operations reaching their first write. These distributions exclude superseded work, launches and closes. Successful owner layouts can include other edits besides workspace selections.

| WM | Displays | Selections verified / received | Successful layouts | Queue p95 | First submission p95 | Verification p50 / p95 / max |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 65eee3d | 1 | 317 / 317 | 319 | 0.297 | 8.095 | 27.684 / 41.649 / 76.307 |
| 1483c8c | 1 | 444 / 445 | 445 | 0.305 | 8.462 | 28.294 / 43.865 / 148.518 |
| 32d3102 after a manual guardian restart | 2 | 11 / 11 | 11 | 0.389 | 10.327 | 32.718 / 65.524 / 65.524 |
| 49193d1 | 2 | 54 / 54 | 54 | 0.233 | 9.702 | 27.497 / 43.856 / 90.076 |

One earlier selection was superseded. None of these submission p95s meet the proposed 5 ms input-to-submission target. The receipt clock starts later than a physical key press. Visible presentation and physical delivery are unmeasured. There is no live predecessor series with these same endpoints, so an overall speedup ratio is unknown.

The last session had six local launch inputs. One was busy. All five dispatched launches were placed and all five closes were confirmed. Four timed splits had medians of 403.53 ms through verification, 282.53 ms from launch to first candidate, 89.52 ms from candidate to verification and 0.088 ms for planning. Four timed removals took 54.74 ms median from missing evidence to confirmed reflow. The small sample and different start events matter. Do not sum separate medians. The biggest measured delay for opening was waiting for the app to publish a window.

## Docking failure and repair

[Sanitized observations](sources.json) record the failure and both recoveries. The last writer had one display. The bar recognized two while the supervisor remained in `waiting` with zero shortcuts and ten topology failures. A separate login-context preflight passed. Restarting only the dormant guardian restored two banks and 56 shortcuts on exactly the same executable. One checkpoint entry could not be matched. It was left alone. No vendor was started.

The supervisor blocked on worker I/O and previously consulted `NSScreen` before each new worker. A stale list in that process fits the evidence. The precise API that returned the stale data was not instrumented. The [fix](../../../phases/WindowManager/README.md#connecting-a-monitor) removes this dependency and remembers the last visible slot of each bank. The patched app rejoined two already connected displays. One entry again lacked a match. A transient zero-fresh-bank status on the bar cleared without intervention. All 50 successive checks after that reported both banks fresh, two confirmed panels, 56 shortcuts, and zero further rebinds.

Five real disposable worker processes exercised simulated attachment changes and reaping. The input corpus includes a closed lid, negative origins, folded navigation, reused display numbers, invalid lifetimes and interrupted observations. A physical detach and reattach on the patched build is still a separate check. Startup does not replay window moves from the saved state.

## Process cost

[Eight intervals](costs.json) · Each pair is two consecutive minutes, 241 simultaneous samples per minute at nominal 4 Hz. Physical footprint is a median of sample-wise sums. CPU is percent of one core, with extra CPU charged for reaped helpers shown separately. Wakeups are process counters. They cannot establish total machine power. RSS, physical p95/p99, maxima and interval lengths remain in the aggregate. No scheduled user input, controlled idle, presentation timestamps or screen recording.

| Release | Displays | WM median MiB | Bar median MiB | Combined median MiB | Combined peak MiB | CPU % + reaped % | Interrupt / package-idle wakeups per s |
| --- | ---: | ---: | ---: | ---: | ---: | --- | --- |
| 65eee3d WM, earlier bar | 1 | 29.88 / 17.45 | 36.49 / 36.52 | 66.42 / 53.97 | 66.89 / 54.17 | 3.111 + 0.681 / 3.890 + 0.529 | 60.83 / 6.44 and 77.57 / 11.43 |
| 1483c8c WM, d72399c native-only bar | 1 | 16.00 / 16.19 | 17.63 / 25.88 | 33.60 / 42.22 | 33.96 / 88.16 | 1.950 + 0.567 / 5.253 + 0.549 | 45.04 / 8.58 and 98.43 / 18.83 |
| 32d3102 signed suite, shared profile | 1 | 13.70 / 13.59 | 17.69 / 17.72 | 31.36 / 31.31 | 31.47 / 31.89 | 1.168 + 0.492 / 1.161 + 0.606 | 25.33 / 5.05 and 25.14 / 5.57 |
| 49193d1 WM, same signed bar | 2 | 15.33 / 15.33 | 18.47 / 18.50 | 33.80 / 33.83 | 34.14 / 33.92 | 1.605 + 0.601 / 1.577 + 0.467 | 24.63 / 9.73 and 24.56 / 9.50 |

First two pairs included desktop activity. During the second release the bar itself exceeded 64 MiB for 31 samples with 72.20 MiB peak. Outside processes included signing checks. Do not assign that peak to signing or discard it. The profiled and docked intervals had no navigation. No more than two displays have been qualified. A signed update reuses the selected profile. It does not need a second WM or a background theme polling process.

The two [earlier](../initial.json) [active](../repeat.json) samples measured the predecessor alone at 30.53 / 31.02 MiB, 1.562 / 11.104% CPU, 2.34 / 19.36 interrupts and 0.317 / 0.889 package-idle wakeups per second. The patched WM pair alone used 15.33 MiB, 1.048 / 1.046% CPU, **22.17 / 22.14 interrupts** and **8.71 / 8.55 package-idle wakeups** per second. Workloads differed. Reduce wakeups and check navigation tails again before drawing an energy conclusion. The earlier passive observer budget is a separate gate.

## Routing without running another WM

[Three paired repeats per build](routes.json). Each warms up with 20 selections across both banks, then measures 200. The archived historical shell scripts are checked against fixed SHA-256 hashes, copied into a temporary HOME with a private intent directory, and called with a recording no-op in place of the WM. Each command must reach the expected destination and settle its intent. Swift uses the actual owner inbox, planner and transaction code over two synthetic displays with 30 windows and independent simulated frame reads. The additional 5,000-selection runs at 30 and 96 windows have no equivalent legacy run.

| Revision | Helper p50 / p95 ms | Swift p50 / p95 ms | Helper child CPU / native process CPU per request ms |
| --- | ---: | ---: | ---: |
| 65eee3d | 34.955 / 46.286 | 0.065625 / 0.071708 | 27.380 / 0.0670 |
| 32d3102 | 34.740 / 35.748 | 0.064417 / 0.067209 | 25.451 / 0.0646 |
| 49193d1 | 33.305 / 34.994 | 0.063917 / 0.066500 | 24.931 / 0.0645 |

Entries are medians across three complete runs at each rank. The stored distributions include p99 and max. During the first attempt at the profile series, a shell warmup timed out after 2 s in the second repetition. The reason is unknown. [The completed first repeat](sources.json) is kept separately. The profile row uses a full fresh series with unchanged settings. No timed-out run entered a latency distribution.

The resident Swift path avoids process startup per key, shell helpers, shared-file locks and temporary intent records. It retains a bounded pending slot and coalesces superseded absolute selections. The last comparison removed about 33.24 ms of median measured routing time in this fixture. Real effects, key delivery, compositor work and vendor server time are outside the comparison.

## Reproduce

```sh
python3 -B tests/wm_cutover.py                    # archival integrity only
python3 -B tests/wm_cutover.py --require-targets  # ordinary synthetic plan p95
tools/build.sh release halcyon-wm-check
python3 -IB tests/bench/wm.py --compare /path/to/arch-hyprland-dotfiles/macos/scripts
```

For live measurements use `tools/apps.sh status` first, `tools/profile-desktop.sh --live` twice if repeating the pair, and `tools/wm.sh status --json` for aggregate counters before and after each pair. Each sampler invocation covers two minutes and requires the same process graph at both ends. Only whitelisted numeric observations belong here. Never archive the complete health file, a private profile, a live window map, a screenshot or signing material.

[Revisions and first interrupted comparison](sources.json) · [Budgets](../../../phases/G0.T/budgets.md) · [Installed controls](../../../phases/WindowManager/README.md) · [Previous resident series](../resident/README.md)
