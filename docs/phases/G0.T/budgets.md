# Proposed qualification budgets

[Measurements](performance.md) · [Reproducible lab](lab/README.md) · [R1 qualification](roadmap.md)

**All limits on this page are proposals.** Measurements inform the proposed thresholds. Production qualification remains open. Start on the 16 GiB M5. Apply unchanged limits on the M5 Max, repeating production qualification before enabling higher concurrency. Ordinary, heavy and stress refer to the [common tiers](performance.md). Use p95 over individual completed operations, also report p50/p99/max, offered work, deadlines, rejection, cancellation, queue age and loss. A correct unavailable result counts toward responsiveness and separately toward availability. Fail a functional case if the required provider was healthy and the data never became useful.

## Response budgets

| Interval and scope | Proposed limit | Evidence and missing link |
| --- | --- | --- |
| Indexed lookup, ordinary | p95 ≤ 0.05 ms, p99 ≤ 0.25 ms | ~8.5 ns amortized in Swift. Add scoped lookup and real synchronization |
| Layout mutation through changed-frame plan | p95 ≤ 0.5 ms ordinary, ≤ 1 ms heavy, ≤ 2 ms stress | Raw balanced reflow and transfer at stress under 3 µs p95. Real deltas, app minima and invalidations remain |
| Internal intent admission including queueing | p95 < 1 ms, p99 ≤ 3 ms ordinary/heavy | Paced Swift interactive p95 ≤ 53 µs from receipt. Include security, contention and dispatch checks |
| Normalized event to backend submission | p95 < 5 ms, p99 ≤ 10 ms ordinary | Exclude OS delivery and actual backend response. Timestamp both. Native input never exercised here |
| Warm authenticated local capability or cached snapshot request to last byte | p95 < 20 ms, p99 < 50 ms through heavy, stress p95 < 50 ms | Cached binary transport and JSON codec measured separately. Include filtering and framing in R1. Report new-process CLI invocation separately, target ≤ 100 ms p95 warm |
| Cached status while provider unavailable or blocked | Every scripted case < 250 ms, show stale/unavailable, age, epoch and cause | Small socket circuit < 0.2 ms worst for these samples. Stall already declared. Do not wait for refresh |
| Cold observation, including process launch | Typed answer or explicit reason within 2 s on every qualification trial | 30 fresh read pairs peaked at 279 ms. Try 1.5 s cumulative provider budget, reserve 0.5 s to stop, classify and respond |
| Change publication | p95 ≤ 10 ms ingestion to eligible delivery, ordinary, independent of a slow peer. Coalesce telemetry separately | Exclude provider delay but measure it. Require a reseed marker before delivering data across missed revisions |
| Visible rail | Main-thread update p95 ≤ 2 ms ordinary, ≤ 4 ms heavy. At native cadence ≤ 0.1% missed active frames and no run of 3 misses over 10 min | Ordinary partial bitmap work ~23 µs. Measure real submission and presentation, 60 Hz and actual 100/120 Hz when available. Separate compositor and app costs |
| Human preemption | Close admission on receipt, p99 ≤ 5 ms until pending foreground work invalidated, zero stale new dispatches | Test racing callbacks including an already issued action. A late effect may need an unknown receipt and human attention |

## Resource envelopes

Measure attributable process trees, including short-lived clients and spawned tools, separately from independently running vendors. Compare against the same desktop with Halcyon absent. Keep task counters distinct from a whole-machine difference. Percent CPU means percent of one core. MiB means 2²⁰ bytes. Do not use RSS as a substitute for physical footprint.

| Resource | Proposed budget | Basis and test |
| --- | --- | --- |
| Resident observer and helpers, no capture or UI | Ordinary ≤ 48 MiB steady, ≤ 80 MiB peak. Heavy ≤ 80/128 MiB. Stress ≤ 128/192 MiB | Fixture peaks ~2 MiB for Swift events, ~4.7 MiB for codecs. Reserve space for native runtime, attributed caches and children. Track CLI separately, ≤ 24 MiB each, and reject aggregate overload |
| Native shell incremental footprint | ≤ 64 MiB steady ordinary, ≤ 128 MiB stress, no invisible redraws | Partial drawing peaks 11.1/12.6/21.7 MiB. Windows, GPU and backing-store attribution still missing |
| Retention | After warm-up, no unbounded slope. After 100 attach, gap, disconnect and revoke cycles settle within max(4 MiB, 10%) of warmed baseline by 60 s | Test with 100 clients and active subscriptions. Terminal state, old snapshots, callback contexts, descriptors and helpers return to declared counts |
| Idle with a settled backend | Observer ≤ 0.2% CPU and ≤ 1 interrupt wakeup/s, paired shell ≤ 0.3% and ≤ 2/s incremental with telemetry paused. No per-widget timers | Core waited at ~0.083 interrupts/s including deliberate final wake. Require three 10 min idle periods, report unsolicited backend activity and package wakeups separately |
| Active observation without rendering or capture | ≤ 2 / 6 / 15% CPU across tiers, no periodic provider subprocess on an unchanged stream | Swift paced 0.244 / 1.295 / 4.158%. Offer-driven wakeups ≤ 1.1 per offered event, aim much lower by coalescing. No 10 kHz UI publication |
| Energy and power | Idle incremental system power ≤ 0.15 W, ordinary active ≤ 0.5 W, sustained stress ≤ 2 W excluding capture. Task-only model aim ≤ 0.25 W at stress | Swift stress event task reports ~11.6 µJ/event, ~0.116 W at 10k/s by extrapolation. Whole-system limits are provisional. Require matched measurements above instrument noise |
| Capture worker, one in flight | Incremental peak ≤ 96 MiB at 1080p, ≤ 192 MiB at 4K. Post-acquisition still p95 ≤ 30/80 ms, CPU ≤ 25/65 ms per still, task estimate ≤ 150/450 mJ | Peaks ~64/136 MiB and PNG alone ~62/243 mJ. Measure at least 100 actual authorized frames per size before using a tail gate. End-to-end including acquisition target ≤ 250 ms warm, untested |
| Capture and evidence limits | Default off. Initial profile ≤ 1 still/s per allocation and 2/s total. ≤ 2 in-flight buffers per active stream only after video qualification. Remote default 4 MiB/s burst 8 MiB per principal, 16 MiB max artifact and 60 s lease | A single raw 4K plane exceeds the remote limit. Require resize, explicit alternative profile or refusal. Never silently broaden crop. Include transfer and verification times separately |
| State, events and tasks | 1 in-flight refresh + 1 coalesced follow-up per source. 256 replaceable notices, 32 admitted intents with per-principal fair share, out-of-band revocation flag. At most 32 items or 0.5 ms per drain before reconsidering priority | Prototype two-lane loss requires explicit saturation response and reservation before accepting. A priority queue alone failed. No drop after admission |
| Client isolation | 128 connections per login, 8 outstanding operations per client subject to global limits. 64 events or 256 KiB per subscriber, 16 MiB global outbound cap, 4,096 revisions or 8 MiB shared history, first limit wins | 100 clients × 256 KiB can exceed the global cap. Shed or invalidate slow readers fairly. One gap indicator plus a fresh scoped snapshot, no repeated full copies |
| Widgets | 12 / 50 / 200 aggregate trial tiers, initially ≤ 4 temporary widgets per grant, 16 KiB definition, 64 nodes, depth 6, 10 updates/s, 15 min default lease | 200 instances is a stress fixture. Share providers and throttle to display cadence. On expiry or revoke drop subscriptions and release surfaces. No continuous hidden rendering |

## How to promote or reject

1. Keep modes, hardware, toolchains, display topology, thermal state and power source matched. Counterbalance candidate order. Warm caches separately, collect at least 30 cold invocations, 1,000 warm queries, 10 independent active windows of ≥ 60 s per tier and the idle and recovery windows above. Report failed, late and rejected work alongside latency. Retain no raw activity in Git.
2. Use native signposts at receipt, enqueue, admission, dispatch, provider return, commit, projection, presentation and receipt. Correlate with task CPU, allocation profiles, footprint, wakeups, GPU and energy traces. Verify system power with matched quiet intervals and a qualified energy tool or external meter. If baseline variance masks 0.15 W, report inconclusive. No power qualification was run here.
3. [Regression checking](lab/README.md) compares against these fixtures. Repeat a noisy movement on the same hardware before deciding. A wrong target, concealed gap, leaked process, unavailable recovery path, unauthorized effect, missing required evidence or silent accepted loss blocks regardless of speed. A numerical miss requires investigation, a new result or explicit owner disposition.
