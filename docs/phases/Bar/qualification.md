# Native bar checks · 2026-12-15

**Scope** · The [session handoff](../../../deltas/HAL-DELTA-0006.md) changes who draws the current bar. It does not retire SketchyBar or qualify a permanent shell. [Owner controls and recovery](README.md)

## Repeat without touching the desktop

On Apple Silicon with Swift 6.3.3 and SDK 26.5 run `tools/verify-bar.sh`. The command builds the live executable but only runs fixtures and isolated test children. Use `tools/verify-shadow.sh` separately for the existing offline and R1 checks. The historical [budgets](../G0.T/budgets.md) and prior numerical misses remain unchanged.

| Area | Evidence |
| --- | --- |
| [Workspaces and meters](../../../tests/bar/Check.swift) | Both ten-slot banks, all twenty folded choices, reordered screens, internal workspace fallback, separate expiration, malformed and missing evidence, ten readings, unknown state and delayed samples |
| [Drawing and gestures](../../../tests/bar/Renders.swift) | 1,395 layouts including cutouts, negative origins, narrower widths, every release target on both banks, stale presses and damage. Five private bitmaps match byte-for-byte in debug and release on this Mac. Label, hover, press, release and bank changes match a fresh full paint |
| [Control logic](../../../tests/bar/Hardware.swift) | Synthetic route precedence, fixed and changed audio outputs, bounded volume and workspace arguments. Never sends the proposed effects |
| [Recovery](../../../tests/bar/Session.swift) | Eight partial or ignored writes, missing plugins, changed callbacks, eleven real disposable panel process scenarios, including malformed replies, missing panels, stall, death, owner stop and retry. The predecessor here is a test double |
| [Dependency checks](../../../tests/verify_bar.py) | SwiftPM graph, linked symbols, local signature verification, local gesture boundary and restriction to own-window geometry. Address and Thread Sanitizer runs cover the fixture binaries. They do not certify the live AppKit event loop |

## Live handoff and initial drawing path

Apple M5, 16 GiB, macOS 26.6.2. Two real displays, one at 2× with a cutout and one at 1× with a negative horizontal origin. The predecessor was SketchyBar 2.24.0. No screen image, simulated click or control command was used to test a desktop effect.

1. During development a one-minute session took over from a running five-meter trial. Its callbacks reverted to their originals. Both 34-point panels drew with current readings and workspace banks. The old bar reported all 31 items offscreen. Both passive publications kept advancing while hidden. At expiry the old bar returned with 30 items on screen, its invisible workspace controller enabled and its sleep schedule back to `when_shown`. Neither Halcyon process remained.
2. On `a8da9c8910d47bd6df2b9ba20ba035c0d82ad770`, `tools/bar.sh start 4` followed by eleven `tools/bar.sh status --json` queries eleven seconds apart reconfirmed both panels, two fresh banks and ten available readings at all samples. No sampled Halcyon focus ownership or unconfirmed control request. The separate `tools/bar.sh stop` returned in 537 ms including verification. Readback confirmed the original schedules, original five callbacks, visible items and zero Halcyon bar processes. A second stop was a no-op.

| Aggregate on the second run | Observed |
| --- | --- |
| Main-actor scene updates across both displays | 74 commits, p95 485 µs, maximum 24.052 ms during preparation before handoff |
| AppKit view drawing | 132 draws, last 128 p95 604 µs, maximum 3.247 ms at startup |
| Halcyon physical footprint, two processes | 22.74 MiB median across 11 samples, 22.95 MiB last sample. One sample reached 67.08 MiB, above the 64 MiB steady-state reference, and returned below it by the next sample. Cause unproven |
| CPU, reported seconds 10–103 | Renderer 0.52% of one core, supervisor 0.03%. Reaped child CPU adds 0.55% and 0.09% respectively |
| Wakeups over that interval | Renderer 5.90 and supervisor 1.09 interrupt wakeups/s. Renderer package idle wakeups 0.18/s |

These are short checks with active telemetry. Rates use differences of cumulative process counters over the reported whole seconds. The supervisor republishes periodically, so readbacks lag. Draw and commit durations are separate, rounded up to µs. Percentiles use the most recent 128 entries or all entries if fewer. Physical footprint includes the two Halcyon processes. It excludes external helpers, the old bar and independent WindowServer costs. The CPU breakdown excludes the independent vendor processes and the status command.

## Correcting the memory result

A faster independent sample showed that the 67 MiB reading was recurrent. The monitor's normal heartbeat runs just before many paints, so its footprint field alone is a poor estimate of peaks. We kept the same layout, font, hit testing, sensors, refresh cadence and two screens. The new [backing](../../../packages/bar/Backing.swift) repaints the damaged region of a fixed-size sRGB strip at each display's scale. AppKit receives an immutable image via `updateLayer`. All five original bitmap files reproduced exactly. No live pixels were captured.

The comparison used 721 reads of both Halcyon processes at 250 ms requested intervals via `proc_pid_rusage`. Sampling was independent of the two-second refresh. The original ran warm. The replacement started cold. Concurrent build activity varied. These are observations from two short runs and do not isolate every contribution to CPU or WindowServer work.

| Two-process measure | AppKit draw callback · `66f5ce9483a1bbcb7fbbed5bd11348c924fbe949` | Image-backed · `38d9a9725939e1584b5536353e8adc358ea2e518` |
| --- | ---: | ---: |
| Measured interval | 184.67 s | 185.14 s |
| Physical MiB, median / p95 / p99 / max | 62.86 / 66.84 / 67.14 / 67.19 | 19.75 / 19.81 / 19.84 / 21.27 |
| Samples above 64 MiB | 311 | 0 |
| Resident MiB, median / p95 / p99 / max | 54.84 / 55.22 / 55.28 / 55.31 | 51.41 / 52.61 / 56.52 / 56.52 |
| CPU as percentage of one core | 0.292% | 0.381% |
| Reaped child CPU, separate | 0.421% | 0.569% |

Keep the image-backed path. It avoided the repeated physical footprint peaks at modest extra CPU cost in these trials. At approximately 196 seconds the new session reported 96 commits and 192 draws with p95 of 334 µs per two-display scene update and 1,347 µs per view draw. Maximums including startup were 21.715 ms and 3.980 ms respectively. These durations cover separate phases.

After `tools/verify-bar.sh`, repeat the measurement **only with an already active bar**. The [sampler](../../../tests/bench/BarCost.swift) accepts just the same-user parent and child pair with matching executable paths. It checks process birth across samples and prints aggregates. It cannot start or switch the bar.

```sh
.build/check-bar-cost --live $(/usr/bin/pgrep -x -U "$UID" halcyon-bar)
```

The packaged sampler at `2a8d15c64e7e3f6eecc71d163c33e471b09657e6` was also run against the warm image-backed session. This 184.66 s window overlaps the end of the first image-backed interval. Across 721 samples the median was 19.77 MiB, p95 19.81 MiB, p99 19.84 MiB and maximum 20.22 MiB. Median resident size was 51.27 MiB. Together the two processes consumed 0.409% of one core with active telemetry and an additional 0.614% for reaped helpers. Their combined interrupt and package idle wakeups were 4.41/s and 0.24/s respectively. This does not measure total system cost.

## Remaining boundaries

The [idle target](../G0.T/budgets.md) requires paused telemetry and matched longer windows. That test, sustained footprint, energy, process-to-photon latency and native-cadence frame misses remain open. No screen recording, display reconfiguration, induced sleep or wake, physical control click, system sound change, auth prompt, real WM action, vendor restart or logout was undertaken. Future checks should include those owner interactions, full-screen Spaces and display reconnection before considering permanent adoption.
