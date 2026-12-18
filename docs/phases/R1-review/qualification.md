# R1 correction evidence

[Disposition and scope](README.md) · [Correction sources](https://github.com/nkuhanas/halcyon/commit/8349b00c293617a713d9d0620fdb57671f66d586) · [Unchanged targets](../G0.T/budgets.md) · [Historical archive](../R1/evidence/manifest.json)

**Outcome.** All five baseline counterexamples now pass. The [147 new aggregates](measurements/manifest.json) pass consistency checks. The original and new numerical checks each return **2**. Retain the existing limits. The main open issues are new-connection admission, expensive repeated reads, a heavy burst tail and the cost of many client processes.

[Watchdog timing](qualification.md#proof-of-watchdog-overlap) · [Cached reads](qualification.md#interactive-requests-and-contention) · [Mixed load](qualification.md#mixed-pressure) · [Subscriptions](qualification.md#sustained-subscriptions) · [Owner workload](qualification.md#interactive-status-alongside-other-clients) · [Startup](qualification.md#paired-process-startup) · [Idle](qualification.md#quiet-observer) · [Archive](qualification.md#historical-archive--separate-result) · [Reproduce](qualification.md#reproduction)

## Method and boundaries

Measured 2026-12-15 UTC on an Apple M5, 16 GiB, arm64, macOS 26.6.2 (25G83). Swift 6.3.3 (swiftlang-6.3.3.1.3, clang-2100.1.1.101), SwiftPM 6.3.3, SDK 26.5 (25F70), Python 3.15.2, deployment 26.0, Swift 6 mode, strict concurrency complete and warnings as errors. Timings use optimized release products from a clean Git clone at `8349b00c293617a713d9d0620fdb57671f66d586`. Each standard suite copied and verified the same `halcyon-check` binary. The separate owner and startup runners used that build too. Their test driver was committed at [b3b5184](https://github.com/nkuhanas/halcyon/commit/b3b5184cf6049f22a2156cb1220db3aa8bce4dfd). Debug and sanitizer runs are correctness checks. Binary digests identify these builds only.

The workload uses the actual Swift reducer, authenticated local sessions, transport, clients, scheduler, worker supervision, timeouts and output paths with **private fixture inputs**. No production endpoint, vendor invocation, live application, display experiment, input, capture or service was needed. The supervised worker tests spawn the qualification executable and a bounded child inside a private process group. The display tests inject screen arrays. No inference about current desktop contents, actual macOS display ordering on this login, real provider availability, energy at the wall, or physical interaction latency follows.

Times below are milliseconds unless a column says otherwise. Durations use monotonic clocks. Report completed-request percentiles separately from refusals. The Python runners take nearest ranks, suppress p95 below 20 samples and p99 below 100. The summary uses the worst trial percentile. The raw samples stay separate. The load driver, OS and other activity can contribute scheduling noise. The runs took place on a working machine without controlling background activity. CPU percentages divide by one core. Task counters and physical footprint are distinct from RSS and system power.

## Reproductions and fixes

A separate clone at `4d6c1a679602f33092754dc827a69ad20b6e5b0b` received only qualification inputs and entry points. Its production files were unchanged. Each time in this table comes from an individual failing trace. A second build with the final qualification files reproduced the five expected exits and reasons.

| Review case | Reviewed code | Corrected check |
| --- | --- | --- |
| [Missing inventory](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/qualification/Adapter.swift) | Workspace 9 sampled at 1 ms, invalidated at 2 and refreshed without counts or candidate at 3. Still printed `~2` with age 2 and journal `refreshed` | Missing reads at 3, 100 and 4,000, all before the original expiry, leave no count, candidate, report revision, age or sampled time. The membership facet is `partial / incompleteInventory`. Status, snapshot and explanation agree. The journal says `degraded`. A later candidate receives a new generation and no count. Only new count evidence restores `~1` |
| [Watchdog and stop](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/qualification/Watchdog.swift) | Cached request started at 1,501.859. Reap finished at 1,603.491. Answer at 1,604.573 and cancellation at 1,605.054. The owner waited through cleanup | Cached response, cancelled watch, new waiter, stop and waiter EOF all occur while the child is retiring. Listener removed and election retained through final join |
| Watchdog and retry | With a deliberate additional 650 ms delay, cached read took 754.232. Reap at 2,253.779 and retry at 2,254.233 both preceded the reply at 2,255.422. Probe missed the retry state | During the same delay the owner answers, settles cancellation, keeps one waiter, survives the retry deadline, discards a buffered late frame, then reseeds exactly one replacement in epoch 2 |
| [Standalone invalidation](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/qualification/Finite.swift) | A batch `[hint, receipt]` and two calls `[hint] [receipt]` both became `protocolError` on the first receive | One request, consume one or two batches, count the hint, reject torn data and report `unavailable / invalidated`. Also covered empty intermediate reads, `--fresh`, intact results, disconnect, wrong event, duplicate receipt, trailing hint, excessive batch and strict wire framing |
| Additional screen regression | With valid display IDs 1 and 2 and reversed screen order, the old mapping labeled **both** banks `reported-mismatch` | Both roles correct with reversed order and nonordinal IDs. Reject missing, duplicate, extra, wrong-primary, unknown or out-of-range values. See [the pinned producer and native references](suite.md#sketchybar-is-a-data-dependency) |

**Why the count could revive.** A report and a later absence used the same reason code. Comparing that label treated the older sample as evidence for the new attempt. [Desktop](../../../packages/core/Desktop.swift) now separates report provenance, quality and attempted sequence. On incomplete replacement the indirect inventory retires together, including aliases and coverage. A failed read can keep stale data with its reason. A matching reason alone cannot revalidate it. Independently, the [session regression](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/bench/corrections.py) checks `--fresh`, cache, bank scope, JSON and text, journal and health. Expected row and fields after loss are `owner.9 … ?`, `windowUniverse = unavailable` and `completeMembership = false`. No zero is invented.

A separate private session produced these three `snapshot` text rows in order, with trailing whitespace removed. The identifiers describe synthetic instances only.

```text
owner.9 owner  display.1  —  ~2  w33
owner.9 owner  display.1  —  ?
owner.9 owner  display.1  —  ~1  w34
```

At the middle step `snapshot --fresh --json` omitted both `occupied` and `reportedOccupied`. The corresponding `explain` record carried `change = degraded` and `reason = incompleteInventory`. The same membership reason appears on valid indirect reports. Clients should consult evidence presence, quality and age together.

**Standalone deadline.** [OneShot](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/packages/runtime/OneShot.swift) uses one 1,500 ms interval starting before opening the port. Hints preceding the receipt invalidate it. The client cannot repair that cut by silently sampling again. A typed failure preserves the reason without returning the torn snapshot. A real worker delivered two framed events. A separate test withheld the receipt after spending 750 ms before the hint. Timeout was 1,501.220 ms including harness overhead. It did not get a second deadline. Cleanup is part of finite caller latency. This is separate from the session's cached response path.

**Independent desktop check.** A read-only process count and start-time check found one AeroSpace process and one SketchyBar process predating the pass. No production Halcyon observer was running. No vendor commands, keystrokes or window manipulations were used to test them. This is evidence of process continuity only. Application responsiveness and event routing were outside this pass.

**Passive boundary.** [The read profile](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/fixtures/aerospace-read-profile.json) allows only pinned version and fixed subscription vectors. The [build guard](../../../tests/verify.py) checks the allowlist, dependency graph, source and release image, including absence of `list-` verbs and qualification effect symbols. [Reader](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/integrations/aerospace/Reader.swift) uses the same source for shared demand, `--fresh`, startup, reconnects and standalone reads. Aged or absent rail files cannot cause an active fallback. Static scans support code review and failure fixtures. They cannot certify future third-party behavior. The additional screen-order read is confined to the supervised worker. Screen objects stay within an autorelease scope. The bar file carries no topology generation, so even a coherent present-day match stays indirect.

## Proof of watchdog overlap

[Feed](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/packages/runtime/Feed.swift) owns the port until it detaches. It stops polling that descriptor, marks `retiring`, records the source gap and completes the failed attempt. A single serial lane closes, drains and reaps. No live poll turn joins that lane. While retirement is pending, stale-field deadlines remain active but an overdue retry cannot spin the owner. Completion wakes the control socket. A nonblocking barrier check precedes replacement. Late attach and read results at or past their deadlines are refused. [Session](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/packages/runtime/Session.swift) closes the listener and settles all channels before waiting at the outer lifetime barrier. Keep the login lock until cleanup returns, even on error. If the OS cannot reap a child, final exit can still wait. A delayed reap blocks provider replacement.

The fixture signals the client **from inside cleanup**, after a successful stale cached read near 1,400 ms. The second worker read stalls and attempts to send late at 1,540. The stop case uses the real 100 ms drain. The retry case adds 650 ms to cover the whole first 400–480 ms backoff and confirms buffered bytes with a non-consuming peek. It issues another cached read during the real drain. The test checks direct-child `ECHILD` and private group `ESRCH` including the descendant. Its timestamps record return from the native stop, before the group-disappearance check. Replacement must also wait for that check. These are required order assertions in Swift and Python.

| Additional single run · time from stalled request | Pre-deadline reply | Retirement begins | Cache request → answer | Watch cancellation observed | Later action during teardown | Native stop returned | Replacement begins |
| --- | ---: | ---: | ---: | ---: | --- | ---: | ---: |
| Stop | 1,402.530 | 1,501.888 | 1,501.908 → 1,502.829 | 1,503.798 | Stop 1,505.319 → waiter EOF 1,505.475 | 1,604.449 | None |
| Retry | 1,402.037 | 1,501.328 | 1,501.344 → 1,502.268 | 1,502.718 | Native drain 2,154.162, cache 2,154.183 → 2,154.850 | 2,255.623 | 2,255.727 |

The following distribution uses **30 independent runs per case**, excluding the two examples above. Each cell is median / p95 / maximum. The cache budget is <250 ms for each scripted probe.

| Case | Cached response | Retirement to observed cancellation | Total cleanup | Stop to EOF or second cached response during native drain |
| --- | ---: | ---: | ---: | ---: |
| Stop | 1.095 / 2.313 / 3.220 | 1.858 / 3.701 / 4.043 | 102.581 / 103.913 / 104.287 | 0.167 / 0.273 / 0.279 |
| Retry | 1.107 / 2.199 / 2.349 | 1.798 / 3.560 / 3.820 | 754.825 / 757.841 / 757.920 | 0.757 / 1.963 / 2.481 |

Retry cleanup includes the deliberate delay. Actual drain p95 was 103.532 ms. The interval from reap to replacement was 0.096 / 0.223 / 0.317 ms. All 90 groups disappeared, peak concurrent providers was one, no late frame reached state and no channel, reserved outcome, byte or stream remained. Offers include the fixture's authenticated health probes, so exact totals depend on scheduling.

| Cohort | Offered | Admitted | Rejected | Completed | Cancelled | Unresolved | Terminal reservations retained |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Stop | 2,795 | 2,795 | 0 | 2,735 | 60 | 0 | 0 |
| Retry | 2,811 | 2,811 | 0 | 2,781 | 30 | 0 | 0 |

Cancelled watches and pending reads close their sockets. Cancellation is distinct from delivery. EOF marks release of that client. The process also waits for the old worker to be reaped before exiting.

## New measurements on the corrective implementation

### Interactive requests and contention

The [isolated trials](measurements/isolated.jsonl) used actual local sockets with synthetic state. Each row below covers three runs per connection policy. The table shows the **largest trial p95 and p99** among completed requests, in ms. Connect authenticates each time. Reuse authenticates a lease during warmup. Both enforce peer identity. Paced load targets 100 / 1,000 / 10,000 calls per second across 6 / 24 / 100 clients. Burst clients send again after each response. Admission includes peer checks and queueing. Call time starts at the client, excluding process startup and lateness of the scheduled offer.

| Workload · clients | Connect admission | Reuse admission | Connect response | Reuse response | Refused before admission, connect / reuse |
| --- | ---: | ---: | ---: | ---: | ---: |
| Paced capabilities · 6 | 1.619 / 3.194 | 0.365 / 0.818 | 2.570 / 5.443 | 1.178 / 1.847 | 0 / 0 |
| Paced capabilities · 24 | 1.949 / 3.384 | 0.511 / 0.985 | 3.200 / 6.995 | 1.361 / 2.654 | 0 / 0 |
| Paced snapshot · 6 | 1.715 / 3.864 | 0.297 / 0.787 | 2.793 / 6.227 | 1.012 / 1.830 | 0 / 0 |
| Paced snapshot · 24 | 1.221 / 3.525 | 0.426 / 1.128 | 1.932 / 5.750 | 1.522 / 4.212 | 0 / 0 |
| Paced snapshot · 100 | 30.259 / 37.505 | 25.471 / 31.519 | 39.453 / 45.993 | 33.966 / 38.704 | 80 / 0 |
| Burst snapshot · 6 | 0.896 / 1.122 | 0.127 / 0.244 | 1.195 / 1.570 | 0.444 / 0.768 | 0 / 0 |
| Burst snapshot · 24 | 12.074 / 49.666 | 1.055 / 1.696 | 18.314 / **66.588** | 2.492 / 3.388 | 0 / 0 |
| Burst snapshot · 100 | 38.495 / 51.143 | 25.469 / 30.807 | 49.647 / 57.898 | 32.458 / 38.089 | 81 / 0 |

Of 36,120 snapshot offers, 35,959 completed and 161 were explicitly rejected at capacity in two 100-client trials. All 12,060 discovery offers completed. No failed or undelivered calls. The 32-slot bound held. Every participant made progress. Rejection is safe behavior and a numerical miss. No rejected call enters a latency percentile. The largest ordinary six-client paced snapshot took **187.917 ms** on a new connection. Six samples in that trial exceeded or equaled 50 ms. A favorable p95 alone does not establish consistent owner responsiveness.

Against admission <1 ms p95 and ≤3 ms p99 through heavy, connect missed in 3/3 ordinary and 2/3 heavy paced snapshot runs, all six paced capabilities runs and 3/3 heavy burst snapshot runs. Heavy burst reuse missed admission twice. The <20 ms p95 warm goal held through heavy, but one 24-client burst connect trial missed the <50 ms p99 goal. Stress met the <50 ms p95 goal on completed reads. The [standalone discovery recheck](measurements/recheck.jsonl) completed all 12,060 additional offers. All six new-connection trials missed admission. All six reuse trials met it. Largest recheck response p99 was 7.507 ms.

**What to address first.** In the first isolated suite, across 6 and 24 clients on new connections, 4,289 completed requests took at least 1 ms to admit. The measured authentication interval accounted for at least half of 4,129 of those. The measured queue component reached 1 ms on 26. These are paired stages of the same operations. They do not establish a root cause inside Security.framework. Preserve fresh login validation, exact build identity and revocation. Prefer an already authenticated bounded lease for interactive bursts. Measure accept-to-auth scheduling, code verification, owner handoff and tail contention separately before changing policy. A microbenchmark of queue insertion would miss this problem.

### Mixed pressure

[18 ten-second runs](measurements/mixed.jsonl), three per row. Each has the listed healthy subscribers, a blocked subscriber, a paused provider, 100 / 1,000 / 10,000 synthetic hints per second by tier and three warm clients reading status, health and snapshots. Read frequency is **per client**. All 14,040 requested measurements completed. Including setup and diagnostics, 14,965 offers were admitted, 14,947 completed and 18 deliberately blocked streams cancelled with undelivered outcomes. No outstanding reservations, overlapping refreshes or healthy gaps. Every stall probe explicitly showed stale state. Observer task costs exclude readers and driver.

| Watchers · reads/s each | CPU % range | Budget % | Largest read p95 | Largest healthy notice p95 | Slowest cached stall probe |
| --- | ---: | ---: | ---: | ---: | ---: |
| 6 · 2 | 1.688–1.873 | 2 | 1.814 | 1.307 | 1.525 |
| 6 · 50 | 6.836–7.166 | 2 | 1.585 | 1.302 | 1.111 |
| 24 · 2 | 2.929–3.012 | 6 | 2.057 | 3.214 | 1.488 |
| 24 · 50 | 8.377–9.069 | 6 | 1.649 | 3.906 | 8.797 |
| 100 · 2 | 7.472–8.016 | 15 | 7.365 | 9.410 | 2.174 |
| 100 · 50 | 15.016–15.801 | 15 | 5.524 | 18.673 | 2.423 |

All nine high-rate runs exceeded CPU targets. Low-rate CPU stayed within those limits. One 2 Hz ordinary health series missed admission at 1.151 ms p95 on 20 reads. There is no p99 estimate for that series. The notice threshold applies at ordinary scale. The largest observed stall time was well inside 250 ms. Each layer should share subscriptions, request data when useful and avoid fetching a full view at frame cadence.

### Recovery, pressure and memory

| Check | Actual result | Interpretation |
| --- | --- | --- |
| Indexed workspace lookup | 4,096 samples per tier. Ordinary p50/p95/p99/max 0.167/0.334/0.458/5.625 µs. Clock p95 0.042 µs | Below 50 µs p95 and 250 µs p99. Reducer p95 was 20.167/35.625/157.625 µs by tier. No layout or visible interaction tested |
| Deterministic qualification pressure | 153,600 offers, 38,400 admitted, 115,200 rejected, 25,200 completed, 13,200 cancelled, 3,491 undelivered, zero unresolved. Peak queued 32. No obsolete dispatch. 1,200 invalidations, p99 20 µs | Synthetic admission and intent. Delivery is a separate dimension. No inference about physical input, OS dispatch or R2 authority |
| Real session overload | 64 simultaneous waiters → 24 admitted, 40 busy. With probes 80 offered, 40 rejected, 40 completed, no unresolved. Cached probe 0.619 ms | Owner capacity remained available. A separate pre-suite check measured 0.849 ms |
| Stalled private provider | 30 isolated CLI launches, median/p95/max 6.604/12.391/13.007 ms. Five joined fresh reads caused one refresh. Separate pre-suite series 7.001/12.475/13.737 | Meets the <250 ms scripted cache bound. This case complements the teardown overlap above |
| Lifecycle and auth | A second signed build from a different checkout was denied both ways, zero payload bytes. Same-build control worked. Spoof, duplicate session, malformed/truncated peers, two source gaps, recovery at epoch 3, gap/reseed, stream cancellation and slow-reader timeout passed | Local peer checks only. No claim of isolation from unrestricted same-user code |
| Retention | Five warm cycles then 100 cycles × 100 clients. 10,500 cancellations with gap recovery. 9 descriptors before and after. At 60 s, physical footprint 4.063 → 5.141 MiB, growth 1.078 MiB. Release-all p95 0.542 ms, max 13.490 ms | Within max(4 MiB, 10%) for this interval. No indefinite retention claim |

### Sustained subscriptions

[Ten one-minute windows per tier](measurements/active.jsonl). The fixture injects 100 batches/s. The owner coalesces replaceable hints before publishing revisions. All 6,660,000 offered hints arrived, final backlog zero in each trial. No subscriber or provider gap, setup refusal, cancellation, undelivered response or unresolved reservation. The session accounted for 1,450 requests including probes. The separate numerical check of this suite **passed**.

The table reports the worst trial value in each column. Combined CPU and footprint are sums within the same interval, including each subscriber process. They exclude the Python driver and external desktop. Physical footprint is the end sample. Publication-to-decode latency includes the client. This measures synthetic changes reaching a client, without any rendering.

| Clients · hints/s | Observer CPU % | Combined CPU % | Observer physical / RSS MiB | Combined physical MiB | Notice p95 / p99 / max ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| 6 · 100 | 1.493 | 2.076 | 3.844 / 10.359 | 20.518 | 1.523 / 2.724 / 10.534 |
| 24 · 1,000 | 2.497 | 4.575 | 4.172 / 10.562 | 71.760 | 3.309 / 9.317 / 61.263 |
| 100 · 10,000 | 7.236 | 16.142 | 5.500 / 11.688 | 301.118 | 11.645 / 16.847 / 137.380 |

The observer alone stayed below its 2/6/15% active ceilings and peaked at 3.875/4.172/5.516 MiB physical by tier. It averaged at most 3.650 interrupt wakeups/s in any active interval. The highest stress observer task energy rate was 0.022 W. There is no matched whole-system power result. At stress, the client cohort alone reached 295.633 MiB. That is a cost of using many native processes as clients. An in-process widget has a different profile. Share subscriptions and the rendering host, stop invisible work, and measure the actual aggregate before shipping a rail. Even within a passing suite the worst stress delivery took 137.380 ms.

### Interactive status alongside other clients

The [owner workload](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/bench/owner.py) gives one status reader a warmed lease and the same scheduler rights as every other process. There is no human priority flag. At each tier inject the usual hints in 100 batches/s and schedule 100 reads at 10 Hz. Rotate three orders over three runs per row. Background clients either subscribe or request full snapshots at 2 Hz each with staggered deadlines. These clients do different amounts of work. The comparison quantifies costs of those workloads, without assuming equal information or freshness.

The [18 windows](measurements/interaction.jsonl) covered 1,800 timed status calls. Counters across all participants include warmups, probes and a few requests scheduled after the window to keep every process alive through the last sample. All 3,960 offers were admitted and completed, zero refused, cancelled, undelivered or unresolved. Host and client counters bracket about ten seconds, starting just before the first scheduled call. “Scheduled” includes driver lateness and client work from intended issue. “Call” is the timed local request. No keyboard, rendering or visual latency was measured. Each number is the largest trial value for its column.

| Fixture · background | Admission p95 / p99 | Call p95 / p99 / max | Scheduled p95 / max | Host / combined CPU % | Combined physical MiB |
| --- | ---: | ---: | ---: | ---: | ---: |
| Ordinary · none | 0.268 / 0.664 | 1.071 / 1.756 / 1.781 | 6.136 / 7.489 | 1.550 / 2.024 | 6.829 |
| Ordinary · 5 subscriptions | 0.432 / 0.516 | 1.332 / 2.318 / 5.622 | 6.586 / 11.532 | **2.011** / 3.054 | 21.190 |
| Ordinary · 5 polling clients | 0.304 / 0.594 | 1.460 / 2.913 / 4.262 | 6.451 / 8.160 | **2.110** / 3.155 | 22.784 |
| Heavy · none | 0.405 / 0.618 | 1.607 / 3.382 / 6.830 | 7.282 / 13.424 | 1.677 / 2.341 | 7.204 |
| Heavy · 23 subscriptions | 0.419 / 0.975 | 1.683 / 2.433 / 3.229 | 7.351 / 8.053 | 3.262 / 6.222 | 73.322 |
| Heavy · 23 polling clients | 0.292 / 0.528 | 1.570 / 2.179 / 2.971 | 6.623 / 10.638 | 4.594 / 9.642 | 85.244 |

The warmed owner path met the response and admission thresholds in all 18 windows. Three ordinary windows exceeded the 2% observer CPU goal, one with subscriptions and two with polling. Keep those misses. Optimize unnecessary sampling and view construction before increasing concurrency limits. At 24 clients the worst combined cost with polling was 9.642% of one core and 85.244 MiB. The same fixture tier with subscribers reached 6.222% and 73.322 MiB. Measure the actual suite again with native components and separately attributable providers.

### Paired process startup

A pristine release of the reviewed baseline and the release of the corrective implementation each held an independent private session. [The startup comparison](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/bench/owner.py) alternated order on every pair, discarded ten warmups per build and measured 200 new `status --json` **qualification client** processes per build. Call wall time includes process creation, authorization, cached request, exit and harness JSON decode. Child CPU comes from the driver's reaped-child counter. Both sessions accounted for all 211 requests including setup. No failures, cancellations or refusals. The observer memory columns are single end samples.

| Product | Call p50 / p95 / p99 / max ms | CLI CPU p50 / p95 / p99 / max ms | Observer physical / RSS MiB |
| --- | ---: | ---: | ---: |
| `4d6c1a6` | 5.205 / 6.210 / 8.662 / 10.012 | 3.680 / 4.429 / 5.226 / 6.018 | 3.282 / 9.344 |
| `8349b00` | 5.796 / 6.697 / 9.479 / 10.409 | 4.217 / 4.948 / 5.558 / 6.745 | 3.469 / 11.812 |

**Tradeoff.** New CLI wall p95 rose 7.9% and child CPU p95 rose **11.7%**. The wall-time target of ≤100 ms p95 is generous here. The CPU increase deserves review. `otool -L` shows a new AppKit dependency in the shipping executable. These paired builds include the whole correction, so the experiment cannot attribute all cost to framework loading. The display correction prevents wrong-bank attribution. Retain that correctness, reuse bounded connections for repeated reads and avoid one CLI process per widget. Recheck launch and client memory on signed products. Consider separating a native worker only if profiling shows a material end-to-end benefit after accounting for its extra authentication, packaging and recovery.

### Quiet observer

Three fresh [private sessions](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/bench/isolated.py) each settled for three seconds after a successful seed. Sample the observer at either end of 600 seconds with no clients. The first measurement used a standalone driver with the same operations now in [owner.py](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/bench/owner.py). These long idle windows overlapped the independent sustained subscriber workload in other test namespaces. Each observer used an in-process fixture. Only its own task counters contribute here. The host was not system-idle.

| Trial | CPU % of a core | Interrupts/s | Package wakeups | End physical MiB | End RSS MiB | Extra refreshes | Descriptors before → after |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 0.00003 | 0.005 | 0 | 2.797 | 8.656 | 0 | 9 → 9 |
| 2 | 0.00009 | 0.005 | 0 | 2.829 | 8.625 | 0 | 9 → 9 |
| 3 | 0.00008 | 0.005 | 0 | 2.829 | 8.672 | 0 | 9 → 9 |

Each host was below the 0.2% CPU, 1 interrupt/s and 48 MiB ordinary observer limits. The tiny CPU values come from 0.163–0.543 ms of task CPU over each window. The integrated observer with a real subscription, worker, version checks and external WM is a separate measurement.

## Historical archive · separate result

The [original manifest](../R1/evidence/manifest.json), all archived rows and [strict verifier](../../../tests/evidence.py) are unchanged. The Git tree for `docs/phases/R1/evidence` is `30aaaa98cf83ff0654c25cf4f4f9b7b48c385cd2` at the reviewed base and the corrective revision. It contains **227 aggregates** from the prior work including 32 exploratory records. The archived release was built from `fef346f3c559e20a0861a00f7075f8c4c14305f9`.

- Offline archive consistency passed. Separate `--require-targets` **exited 2**. Recorded numerical misses include admission on fresh connections and some reused connections, a 54.394 ms capability response p99, a low-frequency health admission and CPU in all nine high-frequency mixed runs. See [original measurements](../R1/performance.md) and [the prior transient provider outage](../R1/05-verification-evidence.md#supplemental-clean-checkout-and-observed-backend-delay).
- That archive had no snapshot capacity refusals in the standard isolated workload. The new run had 161, explicitly reported above. Do not discard these runs, overwrite history, pool percentiles or infer causality from unpaired series. The two archived teardown pointer discrepancies remain indeterminate. There was no new pointer test.
- No current live provider, full three-process idle, cold observation, active desktop, power or graphical qualification follows from replaying old results. The changed mapping needs an independently authorized, read-only comparison on an existing extended arrangement. The smallest check brackets one passive read with stable bar file contents, two nontrivial screen IDs and their order. Verify both bank assignments, chosen and visible slots and no change to the existing desktop. A skewed bracket must remain inconclusive. Neither new display creation nor changing the topology is needed.

## Reproduction

Use a fresh checkout of the submitted commit on the approved Mac with the existing Swift toolchain and the already prepared Python environment for the historical verifiers. Resolve the root of the prepared checkout as `ORIGINAL`. The isolated session checks require an eligible existing local GUI login for peer identity. Never run the historical live probes. No step here uses `--live`.

```sh
set -eu
ORIGINAL=$(git rev-parse --show-toplevel)
REV=$(git -C "$ORIGINAL" rev-parse HEAD)
WORK=$(mktemp -d)
git clone --local --no-hardlinks --quiet "$ORIGINAL" "$WORK/candidate"
cd "$WORK/candidate"
git switch --detach "$REV"
test -z "$(git status --porcelain)"
git diff --exit-code 4d6c1a679602f33092754dc827a69ad20b6e5b0b -- \
  SPEC.md SPEC-0.1.0.md contracts docs/discovery docs/phases/P0.0 \
  docs/phases/G0.T docs/phases/R1 tests/evidence.py
git diff --exit-code 8349b00c293617a713d9d0620fdb57671f66d586 -- \
  Package.swift apps integrations packages tests/qualification tools/build.sh
tools/verify.sh
"$ORIGINAL/.venv/bin/python" -B docs/phases/P0.0/verify_bundle.py
"$ORIGINAL/.venv/bin/python" -B docs/discovery/verify.py
"$ORIGINAL/.venv/bin/python" -B docs/phases/G0.T/verify.py
git diff --check
test -z "$(git status --porcelain)"
```

**Result.** Both debug and release passed with warnings as errors, strict concurrency, signed-product verification, dependency and symbol guards, fixed passive command vectors, deterministic replay and the existing synthetic graphics model. Three independent blocks of 128 seeds × 96 steps gave 36,864 oracle observations per build mode. All three historical validators passed. The historical G0.T verifier describes its original gate status. D23 was accepted subsequently.

Run sanitizers, regressions and the numerical verifiers independently. The cross-build check needs a separate trusted build in `ORIGINAL` using `tools/build.sh release`. An ad hoc identity can differ by checkout. The peer checks use the current login, audit token and exact build requirement. Do not weaken the peer check to make two builds compatible.

```sh
tools/sanitize.sh
python3 -B tests/bench/build_identity.py --other "$ORIGINAL/.build/release/halcyon-check"
python3 -B tests/bench/corrections.py --trials 30
python3 -B tests/bench/isolated.py --check .build/release/halcyon-check
python3 -B tests/bench/load.py --check .build/release/halcyon-check overload
python3 -B docs/phases/R1-review/verify.py
```

Each sanitizer independently built the debug qualification product and ran core, private session, framed finite worker, watchdog-stop and watchdog-retry. ASan and TSan passed with no reported finding. The independent [parity comparator](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/bench/ScreenOrder.swift) is only type-checked offline. Its [Python mapping](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/bench/production.py) is exercised with synthetic one-, two- and three-screen inputs and invalid orderings. The earlier live checker shared the mistaken assumption that the ordinal was an ID. No new live bracket ran.

Run each strict command separately. **Exit 2 means numerical misses** even when the archive is structurally consistent. A failed invariant or build is a separate failure. Do not convert the strict status into a pass.

```sh
python3 -B tests/evidence.py --require-targets
```

```sh
python3 -B docs/phases/R1-review/verify.py --require-targets
```

### Negative controls on the reviewed revision

Use two scratch clones. Build the baseline clean **before** overlaying any tests. This also permits the paired startup comparison. Do not run an earlier observer against a desktop.

```sh
BASE=4d6c1a679602f33092754dc827a69ad20b6e5b0b
git clone --local --no-hardlinks --quiet "$ORIGINAL" "$WORK/prior"
git -C "$WORK/prior" switch --detach "$BASE"
(cd "$WORK/prior" && tools/build.sh release)
python3 -B tests/bench/owner.py startup --reference "$WORK/prior/.build/release/halcyon-check"

git clone --local --no-hardlinks --quiet "$ORIGINAL" "$WORK/red"
git -C "$WORK/red" switch --detach "$BASE"
for f in Adapter Check Finite Watchdog; do
  cp "tests/qualification/$f.swift" "$WORK/red/tests/qualification/"
done
(
  cd "$WORK/red"
  git diff --exit-code "$BASE" -- Package.swift apps integrations packages
  tools/build.sh release
  for probe in core finite ordinal watchdog-stop watchdog-retry; do
    rc=0
    .build/release/halcyon-check "$probe" || rc=$?
    test "$rc" -eq 1
  done
)
```

Check each failure reason against the counterexamples above. Require the specified failure for each case. The same four Swift qualification sources build on the proposed revision, where all five probes must pass.

### New workload runs

From the clean candidate directory run the following serially. They use private local test namespaces and bounded synthetic providers. The standard runner prints a private result directory. To enforce budgets on a new run, supply that path and its suite name to `python3 -B tests/evidence.py --folder "$RESULTS" --suite "$SUITE" --require-targets`. Keep local binaries, raw records, identity data and transient files out of Git. Remove only the scratch directories created for the run when finished.

```sh
python3 -B tests/bench/suite.py isolated
python3 -B tests/bench/suite.py mixed
python3 -B tests/bench/suite.py recheck
python3 -B tests/bench/suite.py active
python3 -B tests/bench/owner.py idle
python3 -B tests/bench/owner.py status
git diff --check
test -z "$(git status --porcelain)"
```

The [measurement manifest](measurements/manifest.json) and [review verifier](verify.py) cover only the new aggregate packet. They reuse the original consistency checks and limits without changing the archive. The watchdog examples use times relative to synthetic issue, with no system identifiers. `sum` is the aggregate of terminal counters, distinct from each individual run's accounting. All timings, scope exclusions and misses belong to the indicated workloads.
