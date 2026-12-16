# Performance and resource evidence

[Review guide](README.md) · [Distributions](distributions.md) · [Coverage](qualification.md) · [Provisional G0.T limits](../G0.T/budgets.md)

## What ran

Apple M5, 16 GiB, macOS 26.6.2 arm64. Apple Swift 6.3.3 (`swiftlang-6.3.3.1.3`, driver 1.148.6, Clang 2100.1.1.101), SDK 26.5. [SwiftPM release](../../../tools/build.sh) uses `-O`, Swift 6 mode, full strict concurrency, warnings as errors, deployment target 26.0 and no automatic dependency resolution. The Mac's normal activity continued. No power-source, thermal or background-workload control was attempted. A process-only interval cannot establish the incremental cost to the whole system.

| Cohort | Code and workload |
| --- | --- |
| Original reports | [Offline](../Offline/performance.md), both preserved 247-row data sets. The original repeat reached 18.73 ms p99 in paced playback. |
| Base rerun | `4f8672ff214d04c7cd28e7c3c494ec5120d72dad`. Three 6-case rendering trials plus 600 s paced playback from an isolated release build. [19 records](evidence/previous.jsonl). |
| First integrated pass | `1b64aa8180fc3a3bfcd36cb0d3c0c66020b87edd`. [Offline](evidence/first-offline.jsonl) and [native fixtures](evidence/first-native.jsonl). Preserved before the quiet-change delay adjustment, inspector changes and follow-up fixes. Local development continued during the deliberately paused bitmap sleeps. |
| Measured candidate | `6018130678995de3b7a68db695b5f20f3c47f02d`. Independent clean checkout. [Offline](evidence/offline.jsonl) and [native fixtures](evidence/native.jsonl). See [manifest](evidence/manifest.json) for the source tree and artifact hashes. The later review commit includes the evidence itself. The controlling session restarted during the last paused interval. The benchmark process completed all 247 records and independent packing reproduced the output byte for byte. The native cohort started afterward in the same clean checkout. |
| Follow-up measurements | `0aa7a42aff9913320e491052e720d601fe55898e` adds exactly three test and profiling files to the measured candidate. The verifier checks that relationship. [Ten desktop repeats](evidence/recheck.jsonl) and [a separate paced profile](evidence/frame-costs.json) preserve the original measurements. |

**Interrupted first attempt.** Before completing the first integrated native cohort, the benchmark exited 1 during its first IPC job. [The interruption](evidence/interruption.json) contains all 15 completed inventory, draft and profile rows plus the two timeout reports and one disconnect. No complete IPC row was available. Elapsed and awake clocks later diverged substantially on this machine. A suspension is plausible. Its timing relative to that particular watchdog is unknown. No timeout was extended. The entire native cohort restarted from trial one at the same SHA, with private fresh directories and no power changes. Only complete cohorts enter the tables.

## What changed

| Interval | Measured result on the candidate | Disposition |
| --- | --- | --- |
| First hint to fresh synthetic inventory | 3.400, 3.750 and 6.711 ms worst p95 across the 30, 150 and 1,000-window tiers. The previous implementation took 140.265, 141.150 and 143.711 ms. | All ten ordinary trials now meet 10 ms. The longest ordinary refresh took 21.62 ms. The fast path applies after quiet periods. Continuous invalidation can still withhold a cut. |
| Active observer CPU | 0.198%, 0.328% and 1.321% of a core. Ten trials at each tier delivered all 2,400 bursts. Each heavy or stress burst caused a deliberate gap and reseed. | Meets the 2%, 6% and 15% CPU limits in this fixture. No missed burst was silently treated as complete. |
| Stationary observer | At most 0.01952% CPU, 0.882 interrupt wakeups/s rounded up and 2.69 MiB at the end of a trial. Three sets of 297 sweeps. Maximum prior age 2.030 s. | Within 0.2%, 1/s and 48 MiB with the scheduled synthetic source. Real platform calls and the working window add costs. |
| Layout and display changes | At 1,000 leaves, folding and reconnecting a 999-deep tree took 2.146 ms p95 in trial two. Trials one and three took 0.686 and 0.673 ms. | The isolated workload uses the 2 ms stress p95 limit. Keep the original miss open. |
| Six clients including a stalled peer | Worst p95 owner round trip 84.0 µs, send to admission 78.8 µs, send to revocation fence 43.3 µs and subsequent cleanup 73.5 µs. Worst p99 send to fence 65.6 µs. | Meets 1 ms p95 admission and 5 ms p99 preemption. These are separate intervals. The slower owner round trip peaked at 3.73 ms. |
| Authenticated responses | Worst p95 scoped read 128 µs on the primary, 411 µs across the traffic readers. Reader maximum 7.526 ms. | Within the 20 ms p95 and 50 ms p99 warm limits, including revalidation and serialization. This is a synthetic projection over real private IPC. |
| 10 Hz private playback | Median 4.53 ms, p95 13.71, p99 18.98, max 68.60. Base rerun 5.57, 14.21, 18.94 and 60.97 ms respectively. No late slots in either run. | Lower median and 5.09% CPU versus 5.64%. No demonstrated p99 improvement. A 100 ms slot cannot qualify a 60 or 120 Hz screen. |

### Where time and memory went

**Shared providers.** Over 512 turns, 24 consumers saw 135,168 fields. A single source performed 31 reads and 92 metric samples. Independent stores needed 744 and 2,208. Projection p95 fell from 34.83 to 14.88 µs. The readings remain per-consumer projections. A slow provider must still be isolated.

**Authenticated pressure.** Caching one validated encoding per enrolled view reduced worst p95 admission from 481.9 to 78.8 µs and broker CPU from 3.57 to 1.52 ms per cycle. The readers completed 84,052 requests across three trials versus 64,355 uncached. All six client processes together used up to 21.46 MiB. The eight-process group, including owner and broker, reached 34.39 MiB at interval end and 7.21 ms of CPU per cycle. Saturated clients drove **390% of one core** for the group during a busy interval. The highest busy interrupt rate for the group reached 14,788 per second. The short two-second idle control peaked at 0.0911% CPU. The latter cannot establish long-term idle cost. This rules out unconstrained polling as a steady-state design. Use change subscriptions and client demand. No projection encoding is reused after the grant changes. The cached runs admit all 18,432 proposed mutations across the one- and six-client configurations. Every one settles as verified or cancelled. Separate negative and synthetic saturation cases exercise refusal and uncertain outcomes.

**Redraw.** Avoiding off-damage drawing reduced Core Text calls from 159,990 to 25,760 across 1,200 playback frames. There were still 8,460 new shapes on both paths. In repeated split resizes, partial median work took 2.43 ms versus 4.59 ms for full frames. The held owner click improved from 5.71 to 4.99 ms p95, but its maximum rose from 9.89 to 50.41 ms. The separate instrumented 10 Hz run finished all 6,000 slots. Only 350 frames needed full repaint, yet those accounted for 58 of the 60 slowest. Full-frame p95 was 20.17 ms versus 8.59 ms for partial frames. Core Text drawing took 1.61 and 0.63 ms p95 respectively. Shaping took 3.32 and 0.71 ms. The single 47.85 ms maximum came from a partial frame. These marginal distributions cannot identify the cause of an individual outlier.

**Priority for the window trial.** Compare the same scene transition against a stable interval using the local timing summary. First check whether the large repaints actually miss submission deadlines in the window. If they do, narrow the changed regions at grant and panel boundaries while retaining the full-pixel oracle. Do not infer visible frame delivery from the 10 Hz completion rate. The candidate used 25.25 MiB at the end of the uninstrumented playback versus 23.89 MiB on the base.

**Repeatability.** The slow topology trial's p99 reached 5.264 ms and its max reached 24.308 ms. Its worker-thread CPU p95 was 1.309 ms, with a 1.814 ms maximum. At least part of the largest delay occurred outside counted thread execution. The data do not identify the cause or prove that it will not recur. I repeated all 48 desktop cases in ten additional processes with the same implementation and settings. All 480 results matched the expected operation counts. The skewed topology p95 ranged from 0.629 to 0.675 ms. Across all repeated planner cases the largest p95 was 0.053 ms at 30 windows, 0.127 at 150 and 0.686 at 1,000. There is no repeatable case here for changing the deterministic planner. Keep the primary strict gate red and profile scheduling under controlled load before production use.

## Interpreting the measurements

**Owner and revocation.** The [in-memory comparison](../../../tests/offline/Costs.swift) uses 64 warmups. In the candidate, the first warmup resize retires the queued agent layout because its source version changed. The issued model remains outstanding during all timed held clicks, resizes and navigation. The reviewed implementation kept both. Compare this path as an owner workload with the corresponding version's semantics. The revoke-to-view test starts each sample at turn 25 with both outstanding. Real-process measurements separately isolate the owner stream, authority fence and later cleanup.

**Display work.** The [base-compatible renderer](../../../apps/preview/Measurements.swift) uses 48 warmups and 1,000 samples per path and scale. The paced test uses the revocation scene, 120 warmups and 6,000 steps against absolute 100 ms slots. Durations measure work to finish a private bitmap. A late wake contributes to the slot miss test. Neither measurement includes visible presentation. The [separate profile](../../../apps/preview/Profile.swift) compares forced full drawings with the actual requested dirty regions at 2×. Each path uses 120 warmups and 1,200 samples. The text timer, shaping counters and clock pairs incur overhead. Requested area sums clipped rectangles with overlap capped at canvas size. The [headless checks](../../../apps/preview/ShadowChecks.swift) independently compare incremental drawings to full reference pixels. Only an owner-run visible test can measure NSEvent and AppKit stages. Layer submission is the return from the backing layer's display method. There is no display-presented timestamp here.

**Clients.** [Each IPC trial](../../../tests/delegation-ipc/Benchmark.swift) runs 32 warmup cycles, a two-second quiet sample and 1,024 measured cycles. One client repeatedly arranges, queries, submits two resizes, cancels one, loses the other to revocation and reconnects with fresh enrollment. The owner sends one addressed input before cancellation. The six-client version adds four concurrent readers and one blocked reader. The separate uncached six-client control reverses order in trial two. No warm result depends on shared state across two grants. Audit checks continue on the cached path. The intentional traffic loops are saturation drivers, so their CPU use is part of measured client cost. More replies can increase total CPU even when each reply is cheaper.

Each measurement uses local monotonic nanoseconds. Agent send to dequeue includes encoding, transport and decode. Plan and admit covers the broker's typed proposal and reservation. Send to admission includes the client side of ingress and broker queuing. Client request to response includes decoding the reply. Receipt of a revoke to the authority fence excludes subsequent settlement and cleanup. Owner send to fence also includes scheduling and transport. The fence closes authorization in the state owner. It cannot retract already accepted kernel bytes. Busy cost sums task deltas for owner, broker and all clients from the same cycle interval. Summed lifetime peaks need not coincide and summed RSS may include shared pages. No long-term idle claim follows from the two-second sample.

**Sources.** [Native scheduler fixtures](../../../tests/inventory/Costs.swift) run the real main queue, timer, admission, reduction and publication. An injected provider supplies five windows per synthetic application. For each of 30, 150 and 1,000 windows, ten 60-second trials offer respectively 25, 250 and 2,500 signals per burst at four bursts/s after four warmup bursts. Tier order alternates. Above 64 buffered hints a new epoch is required. Every accepted replacement checks the shifted frame and incomplete membership. First signal to fresh includes coalescing and scheduling. It excludes real application, Core Graphics and AX latency. Paired reduction and rail sharing use 32 warmups, then 256 replacement inventories or 512 projection turns. The 24-independent-consumer control measures repeated synthetic sampling and projection, without multiplying real hardware reads. Three separate 600-second stationary intervals keep a consumer on a scheduled observer. Three other 600-second pauses keep rendering and telemetry inactive. The latter cannot stand in for an occluded AppKit window.

**Accounting.** The [tables](distributions.md) use nearest-rank quantiles within trials and show the worst column across trials. This is deliberately conservative. Process CPU is percent of one core. Interrupt and package wakeups are distinct task counters. Modeled task power is energy counter delta divided by elapsed time. Peak physical footprint is lifetime high water. End physical footprint and RSS are separately sampled. The underlying rows retain heap statistics, clock pairs, workload counts and thread CPU where available. The allocation probe in the original suite is independent of timed drawing. No machine identifiers, input payloads or wall-clock traces are included.

## Reproduce

Use full Git history and a new private scratch directory. Run the expensive suites serially. They include over 100 minutes of timed periods per combined candidate run. Use the ordinary [headless gate](README.md) for correctness without repeating long measurements.

```sh
review=$(pwd)
scratch=$(mktemp -d)
git clone --quiet --no-hardlinks "$review" "$scratch/base"
git -C "$scratch/base" checkout --quiet --detach 4f8672ff214d04c7cd28e7c3c494ec5120d72dad
git clone --quiet --no-hardlinks "$review" "$scratch/source"
git -C "$scratch/source" checkout --quiet --detach 6018130678995de3b7a68db695b5f20f3c47f02d
cd "$scratch/source"
python3 -B tests/bench/shadow.py --reference "$scratch/base" --run "$scratch/previous" > "$scratch/previous.jsonl"
python3 -B tests/bench/offline.py --run "$scratch/offline" > "$scratch/offline.jsonl"
python3 -B tests/bench/shadow.py --run "$scratch/native" > "$scratch/native.jsonl"
python3 -B tests/bench/offline.py --verify "$scratch/offline.jsonl"
python3 -B tests/bench/shadow.py --verify "$scratch/native.jsonl"
```

The base rerun used the same three `--benchmark` invocations followed by `--paced 600`, then the reference packing path. For the first pass use its pinned checkout and fresh output directories. `--pack` replaces `--run` to normalize an existing raw cohort. Only normalized aggregates belong in the archive. Preserve the raw runs locally only as long as needed for independent reprocessing.

Use a separate clean clone for the two additional probes. Continue in the same shell so `review` and `scratch` are still defined. The [repeat collector](../../../tests/bench/recheck.py) runs the same full desktop program in ten fresh processes. Each process measures all cases and compares counts with the primary cohort during archive verification. The [paced profiler](../../../tests/bench/FrameCosts.swift) links the release modules and the same private bitmap path. It repeats the revocation sequence for 120 warmups and 6,000 instrumented frames. It measures drawing separately from commit work, plus thread CPU, Core Text draws and shaping. Timing probes add overhead. Frame classes depend on whether the preview requested a full repaint.

```sh
git clone --quiet --no-hardlinks "$review" "$scratch/profile"
git -C "$scratch/profile" checkout --quiet --detach 0aa7a42aff9913320e491052e720d601fe55898e
cd "$scratch/profile"
python3 -B tests/bench/recheck.py > "$scratch/recheck.jsonl"
tools/profile-shadow.sh > "$scratch/frame-costs.json"
cd "$review"
```

From the review checkout, run the evidence and threshold checks separately.

```sh
python3 -B docs/phases/Shadow/verify.py
python3 -B docs/phases/Shadow/verify.py --require-targets
```

The first fails on structural or integrity errors. The second also exits 2 for numerical misses against the named subset. It evaluates the candidate, prints the earlier run separately and does not promote the product. An authenticated request, planner result or fixture render does not qualify a real input-to-presentation deadline. Visible cadence, physical delivery, real AX and vendor cost, total-system energy and any desktop handoff remain open. See the [two historical strict failures](qualification.md) separately.
