# Workspace selection, Moonlight and close focus

**2026-12-16 Pacific** · M5, 16 GiB, macOS 26.6.2, Apple Swift 6.3.3 (`swiftlang-6.3.3.1.3`, `clang-2100.1.1.101`), SDK 26.5. Release builds. Existing two-display desktop for the signed samples. No other WM started.

## Reproduce

Run from the repository root. The archived [verifier](../../../tests/navigation_cost.py) checks hashes, aggregates, sample counts and outcome conservation. It never reads session state.

```sh
python3 -B tests/navigation_cost.py
tools/build.sh release halcyon-wm-check
.build/release/halcyon-wm-check benchmark-selections
```

For separate owner-operated measurements on an already running desktop use `tools/profile-desktop.sh --live`. For receipts, extract only the numeric fields shown in [the example](reflow-receipt.json) from `tools/wm.sh status --json` for one worker lifetime. Never archive the status object. The command, active workload and process lifetimes affect the results.

## Settled repeat on an occupied workspace

The [paired fixture](../../../tests/wm/Bench.swift) uses the production inbox and transaction code with four simulated windows on two displays. After 32 warmup rounds it alternates order for 1,000 pairs. The same absolute selection completes through the settled check or the full transaction path in **the same binary**. The full path takes two synthetic frame reads per request. The settled path takes zero. Neither writes a frame. The new key still supersedes older work. See [D42](../../../deltas/HAL-DELTA-0021.md).

| Archive and source | Settled p50 / p95 / p99 / max µs | Full p50 / p95 / p99 / max µs | Changed key, guard p95 ns per 256 checks |
|---|---|---|---:|
| [Initial](initial.json) `c2c34a0ec4e38944d83b0dd263171444b993420e` | 1.125 / 1.583 / 1.709 / 6.625 | 23.958 / 35.000 / 46.041 / 280.291 | 916 |
| [Stream](selection.json) `0065367dabd4ab30befa7dba01118850922fbfa2` | 0.458 / 0.500 / 0.541 / 18.334 | 10.459 / 10.709 / 11.542 / 18.667 | 250 |
| [Reflow](reflow.json) `299c987edb75d5ec36b8d5671cf53d7574ba8d2f` | 0.458 / 0.500 / 0.583 / 5.292 | 10.792 / 11.042 / 12.875 / 32.958 | 333 |

Nearest ranks, monotonic raw time. The batch repeats one changed sample and is susceptible to compiler optimization. These timings exclude key delivery, executor handoff, real AX reads, cursor movement and presentation. The owner verified relative cursor transfer across screens and a steady outline on repeat. No physical key-to-photon speedup can be inferred.

## Signed interaction

| Receipt | Workspace requests | From stream | Closes resolved | First missing observation to reflow, median / p95 / max ms |
|---|---|---:|---|---|
| [Stream](interaction.json) · `0e4a35c6bd2e` | 24 verified, 2 settled | 2 | 5 of 5, one without AX reply | 45.848 / 60.812 / 60.812 |
| [Reflow](reflow-receipt.json) · `a817ce6dd56d` | 15 verified | 2 | 5 of 5 | 53.576 / 74.759 / 74.759 |

Both samples ended with zero pending or unresolved closes. Missing-to-reflow ends before the final pointer check. With five natural closes each the p95 is the maximum. The median rose 7.728 ms in unmatched workloads. This cannot isolate the cost of choosing focus or establish an improvement. The owner confirmed [the expanded tile received focus](../../../deltas/HAL-DELTA-0023.md). That outcome alone cannot distinguish an explicit corrective raise from macOS choosing correctly.

The first signed sample included one verified stream fit. Window bounds left 34 points above the stream for the rail. The owner verified Moonlight and local navigation. The second sample required no new fit. See [D45](../../../deltas/HAL-DELTA-0024.md).

## Whole desktop during ordinary use

Each row is one uninterrupted interval, 241 samples about 250 ms apart. Four resident processes include the WM, bar and their supervisors. Reaped helper CPU is separate. The archive also includes RSS, component totals and package idle wakeups. This excludes on-demand Capture, WindowServer and user apps.

| WM and bar | Physical MiB p50 / p95 / p99 / max | CPU % of one core + reaped | Interrupt wakeups/s |
|---|---|---|---:|
| [Earlier outline](../outline/press.jsonl) 1 | 37.440 / 39.471 / 39.674 / 40.127 | 2.548 + 0.548 | 53.429 |
| Earlier outline 2 | 40.299 / 42.127 / 42.127 / 42.158 | 3.941 + 0.530 | 80.530 |
| [Stream](interaction.jsonl) 1 | 43.752 / 45.815 / 46.815 / 47.487 | 2.875 + 0.543 | 54.155 |
| Stream 2 | 44.018 / 45.690 / 45.690 / 47.221 | 2.131 + 0.467 | 37.237 |
| [Reflow](reflow.jsonl) 1 | 46.549 / 47.112 / 47.143 / 47.143 | 1.739 + 0.520 | 25.371 |
| Reflow 2 | 46.518 / 46.643 / 46.706 / 46.706 | 1.857 + 0.489 | 25.671 |

The earlier pair used WM `154f6d71842c` and bar `478b870b8cac`. The later pairs used bar `6bdd056b1bdb` and the signed WM builds above. Median footprint increased across pairs. CPU and wakeups fell in the final pair. User activity, application mix, session lifetime and builds vary. These are active samples and do not qualify the [idle observer budgets](../../phases/G0.T/budgets.md) or measure system energy.

**Excluded interval and open risk.** The first attempt at the reflow pair rejected a changed process cohort. The guardian recorded one `interruptedLayout` and a recovery 466 ms later. That is the time between journal events. The full interruption duration and triggering action are unknown. A [terminal receipt](../../../apps/wm-session/Protocol.swift) can report an unverified partial layout without naming the originating operation. A fresh worker took over. The check found two rails, 56 shortcuts and eight matched homes. No input was replayed for the measurement. The repeat pair above used a stable cohort. Preserve the interruption separately from the timing distribution.
