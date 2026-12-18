# R1 measurements · where the time goes

[Qualification methods and reproduction](05-verification-evidence.md) · [Budget source](../G0.T/budgets.md) · [Measured aggregates](evidence/manifest.json) · [Profiling limits](profiling.md)

**The cached live path is fast. High rates of new connections are costly.** Keep one explicit owner and use a bounded authenticated batch for repeated reads. Read state at the rate the client actually needs it. Never try to complete a missing field by indefinitely polling the WM.

All results below refer to the same optimized source, [fef346f](https://github.com/nkuhanas/halcyon/tree/fef346f3c559e20a0861a00f7075f8c4c14305f9), unless labeled exploratory. M5 16 GiB on battery. Times are milliseconds unless marked. Percent CPU is one core. Quantiles use the nearest rank over **completed requests** or delivered notices, with p95 at ≥20 and p99 at ≥100 samples. Percentile columns are independent. Do not subtract percentiles to infer a residual. A dash means insufficient samples or a stage absent from that path. The recorded workload, numerical thresholds and owner acceptance are separate.

## Production process against the real provider

[Live results](evidence/live.jsonl) · [Driver](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/bench/production.py) · [Task counters](../../../tests/bench/meter.py)

| Path | n | p50 | p95 | p99 | Max | Target and interpretation |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| Finite health, new process through parsed result | 30 | 46.055 | 58.244 | — | 99.601 | Every result <2,000. New process and observation tree each time, two unmeasured warmups, no cold disk or reboot claim |
| Within finite refresh | 30 | 40.217 | 52.239 | — | 93.744 | Includes worker startup and collection |
| Within vendor calls, finite | 30 | 14.171 | 18.649 | — | 60.285 | Version and temporary subscription setup, including supervised command overhead |
| Authenticated warm cached snapshot, client through last frame byte | 1,000 | 0.325 | 0.435 | 0.642 | 7.550 | <20 p95, <50 p99. New CLI and new socket per request. Ten snapshots warmed projection caches |
| Same snapshot including CLI launch, output and driver parsing | 1,000 | 5.388 | 7.129 | 8.654 | 55.104 | ≤100 p95. 175.35 commands/s in the sequential loop |
| Accepted connection through admission dispatch | 1,000 | 0.194 | 0.240 | 0.351 | 3.280 | <1 p95, ≤3 p99 on this workload |
| Server auth, including lane dispatch and result retrieval | 1,000 | 0.168 | 0.204 | 0.305 | 1.004 | Subinterval of first connection admission |
| Enqueue through dispatch | 1,000 | 0.003 | 0.007 | 0.009 | 0.013 | Excludes authentication and request decoding |
| Service through view construction or cache hit | 1,000 | 0.005 | 0.008 | 0.013 | 0.072 | Excludes final header encode and socket handoff |
| Batch after first exchange | 999 | 0.064 | 0.333 | 1.409 | 23.046 | First read 0.347. 1,000 reads via one client in 415.911 including CLI and parsing |
| Reused batch admission | 999 | 0.014 | 0.079 | 0.297 | 1.713 | First readable notification through dispatch. No fresh authentication per record |
| Explicit recheck, CLI total | 30 | 250.366 | 318.803 | — | 334.947 | Consecutive rechecks encounter the 250 ms minimum start spacing. Cached response SLO does not apply |
| Explicit recheck wait after dispatch | 30 | 231.014 | 303.141 | — | 312.916 | Includes spacing, collection and response scheduling |
| Actual refresh | 30 | 29.051 | 100.051 | — | 103.530 | Not the full client wait |
| Vendor version query inside refresh | 30 | 21.811 | 88.397 | — | 91.240 | Subscription already attached |
| Per-trial refresh minus timed vendor call | 30 | 5.904 | 15.133 | — | 48.388 | Includes CG, filesystem, normalization, transport and scheduling. Cannot isolate pure Swift instruction time |
| Cached CLI while own worker suspended | 20 | 7.963 | 15.979 | — | 21.624 | All <250. Fields explicitly stale. The joined fresh request took 1,734.866 ms |

The real timed suite returned 30 partial cold answers and 1,000 partial cached snapshots. Two background checks, 994 projection hits. The batch returned 688 partial and 312 stale. The forced reads returned 27 partial, two stale and **one conflicting**. No complete window inventory, no rejected timed reads, no synthetic substitute for the underlying WM. Counts and focus reports do not become authoritative by serving them quickly. This session closed with 2,044 offered, admitted and completed requests including setup and checks. No cancelled, rejected or unresolved operations.

The warmed loop used 3.957 s of client CPU across the 1,000 separate CLI processes. The observer cohort used 0.268 s plus 0.008 s of exited children over 5.703 s, 4.85% of one core. This is a continuous read benchmark. Heavy polling can cost much more than maintaining the cache. Across 452 samples spanning 12 explicit refreshes the observer tree reached **18.283 MiB physical and 47.422 MiB RSS**. The summed per-task lifetime highs reached 18.439 MiB. These are independent maxima. A short-lived client peaked at 2.469 MiB in the samples. Responder heap in use went from 224,512 to 226,336 bytes, descriptors 8 → 8. No sampled breach of the 80 MiB ordinary tree peak or 24 MiB CLI envelope. Sampling can miss transient allocations.

**Separate failure path.** Denying only the test child's access to the pinned CLI returned `unavailable` in 30/30 finite reads. p50 14.223, p95 16.364, maximum 16.653 ms including the restriction launcher. These are safe failures. The healthy-provider sample above still has limited coverage. After the fourth failed shared attach, a cached response took 1.568 ms. Hiding only the rail returned a partial snapshot in 100.814 ms. No zero inventory was inferred.

**Separate later incident.** During a [real provider delay](05-verification-evidence.md#supplemental-clean-checkout-and-observed-backend-delay), every one of eight additional finite reads reported a timeout and no verified facets in 1,281.936–1,296.492 ms. All four interleaved independent version checks timed out. The deadline held while availability failed. Keep this event outside the earlier healthy and restricted-child distributions.

### Cost of evidence freshness

Five adjacent 60 s windows with the same running WM. One-second demand used `status`. Explicit checks used `status --fresh`. No provider hints or source gaps during these observation windows. CPU for the tree includes exited helper CPU. Vendor CPU is the separate long-running AeroSpace task. The driver samples fields on the answer. File publication and actual observation times can differ.

| Policy | Client calls | Checks after seed | Tree CPU % | Interrupts/s | Client CPU s | WM CPU % | Median reported focus age |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Halcyon absent | 0 | — | — | — | — | 11.472 | — |
| Present, idle | 0 | 0 | 0.0018 | 0.117 | 0 | 11.448 | — |
| Demand once per second | 60 | 21 | 0.5825 | 0.717 | 0.972 | 11.553 | 2,331 ms |
| Recheck every 5 s | 12 | 12 | 0.3015 | 1.033 | 0.202 | 11.018 | 606 ms |
| Recheck every second | 60 | 60 | 1.4072 | 2.450 | 0.840 | 10.379 | 959 ms |

Demand can return an aged value immediately while a shared refresh waits. A forced call waits for the attempt, even if the file has not changed. The 5 s row samples after each explicit check. Its small age at response says nothing about the unobserved intervals. These short, ordered windows do not establish causal changes to vendor CPU or system power. Version checks cost a subprocess each. The membership ceiling is still present at 1 Hz. A passive snapshot plus a resumable source sequence is a better long-term investment than more polls.

**One passive subscriber.** A separate 60 s live `watch` produced a seed, eight consecutive changes and an end. One source hint, one refresh during the measured window and zero detected source or subscriber gaps. From journal publication to external JSON decode, the eight notices took 0.642 ms median and 2.710 ms maximum. Too few for a tail estimate. Age transitions can publish changes even without hint traffic. These are not eight observed user actions. The observer tree cost 0.0332% of a core including exited children, 0.1833 interrupt wakeups/s and 9.689 MiB physical at the end. The separate CLI consumed 7.712 ms of CPU total. No activity was injected.

### Settled tree with no consumers

Five seconds to settle, then three contiguous 600 s windows bracketed by health queries. Observer, worker and subscription retained their process birth stamps. Incoming backend activity was allowed. The owner made **zero** refreshes and detected zero source gaps in each interval. No watch was attached.

| Window | Hint notifications | Tree CPU % | Interrupt wakeups / s | Package wakeups total | Physical / RSS MiB at end | Tree energy mJ | WM CPU % |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 59 | 0.00496 | 0.0483 | 1 | 9.689 / 25.656 | 11.737 | 12.911 |
| 2 | 42 | 0.00287 | 0.0383 | 0 | 9.736 / 21.891 | 7.449 | 12.841 |
| 3 | 88 | 0.00765 | 0.0600 | 0 | 9.845 / 21.891 | 13.927 | 14.699 |

All three meet the 0.2% one-core, one interrupt wakeup/s and 48 MiB physical steady-state budgets. The tree's descriptor counts stayed 8/4/5. Its highest summed per-process peaks were 15.282 MiB. The controller alone used at most 0.00176% of one core. This is attributable task cost on an active user machine. The separately running WM, independent test namespaces and compiler jobs rule out inferring a 0.15 W whole-machine increment. The large difference between WM task and passive observer task costs cannot predict what a future native WM would cost.

## Isolated production runtime

[Results](evidence/isolated.jsonl) · [Synthetic source](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/qualification/LocalLab.swift) · [Native clients](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/qualification/LoadClient.swift)

The test-only port replaces AeroSpace with synthetic data and a controllable descriptor. The real host loop, peer authentication, admission, deadlines, projection cache, framing and delivery run in optimized Swift. The synthetic populations are 30/150/1,000 windows, 20/60/200 logical workspaces, 2/4/16 logical displays and 6/24/100 processes. No corresponding windows or displays were created. These scales exercise complete fixtures, whereas the live adapter has explicitly incomplete membership.

### Indexed state, reconciliation and supersession

| 4,096 samples per tier | Lookup p50 / p95 / p99 / max, µs | Reduction p50 / p95 / p99 / max, µs | Heap delta, bytes |
| --- | --- | --- | ---: |
| Ordinary | 0.166 / 0.375 / 0.541 / 9.792 | 10.125 / 23.083 / 35.000 / 712.333 | 158,432 |
| Heavy | 0.125 / 0.167 / 0.291 / 2.500 | 24.459 / 26.125 / 27.083 / 50.125 | 159,792 |
| Stress | 0.125 / 0.209 / 0.417 / 43.417 | 111.167 / 144.708 / 275.250 / 8,414.292 | 52,144 |

[Costs](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/qualification/Costs.swift) alternates prebuilt samples. Ordinary scoped lookup meets 50/250 µs p95/p99. Clock-pair p95 was 42 ns. Retain it in the samples. Timings near the tick resolution are approximate. A 64-lookup batch gave 19.125 µs p95 total at ordinary scale. Heap deltas include test storage and warm-up. Individual outliers such as the 8.4 ms stress commit remain visible. No BSP, human input, backend dispatch, WindowServer effect or frame deadline was exercised.

One real admission structure, 1,200 saturated rounds, 128 offers per round, populations rotating every 10 rounds and costs of 1–4 credits. A separate native Dispatch lane invalidates synthetic foreground intent during service. The issue check waits for that invalidation and tests the supersession fence. This controls the race. The [separate fixture](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/qualification/Scheduling.swift) also treats an already-issued result as uncertain. Neither is an input tap.

| Workload | Offered | Admitted | Rejected | Completed | Cancelled | Unresolved |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Unequal-cost scheduler | 153,600 | 38,400 | 115,200 | 25,200 | 13,200 | 0 |
| 64 simultaneous fresh requests held behind one provider | 64 | 24 | 40 | 24 | 0 | 0 |
| Same overload session including setup, checks and cached read | 80 | 40 | 40 | 40 | 0 | 0 |
| 105 × 100 watch cycles including setup health | 10,509 | 10,501 | 8 | 1 | 10,500 | 0 |
| Snapshot timing samples only | 36,120 | 36,120 | 0 | 36,120 | 0 | 0 |
| Capability timing samples only | 12,060 | 12,060 | 0 | 12,060 | 0 | 0 |

Do not add overlapping rows. 3,491 simulated undeliverable outcomes in the scheduler were explicitly retired. All 100 scheduling principals obtained service while active, between 128 and 2,828 admissions across uneven populations. Maximum 32 issue positions between sampled visits within a round. Admission-only p95 1 µs. Enqueue to issue selection p95 27 µs. Supersession to last invalidation p50/p95/p99/max 14/24/26/54 µs and zero stale new issues. Cached service during overload took 1.215 ms. No unresolved terminal slots.

For churn, warm five cycles and measure 100 more with 100 real subscribed test clients. Force a stale cursor, gap, seed and out-of-band revocation on each. All 10,500 disconnect cancellations were recorded as undelivered. Eight explicit setup refusals were retried before admission. Release of the cohort, including driver coordination, took 0.431/0.664/2.379/17.858 ms p50/p95/p99/max. After 60 s, 9 descriptors remained versus 9 at baseline. Physical footprint 3.813 → 4.907 MiB, 1.094 MiB growth within the 4 MiB allowance. Peak sampled after cycles 4.969 MiB.

### Authentication, saturation and cold connections

Three repetitions per condition. Prewarm each native client and its cached projection. Connect means authenticate a new Unix socket for each request. Reuse means the test client retains a checked serial connection, as in `batch`. The paced trials use a common absolute start 100 ms ahead and stagger attempts at a nominal combined 100/1,000/10,000 per second. Each client waits for its previous response. Burst issues the next request as soon as the preceding one finishes. This is bounded closed-loop load. Include schedule slippage to expose overload and coordinated omission. The completion rate includes the start delay in paced trials.

**Each column shows the worst individual trial statistic**, across three runs. Rows within a tier have the same requested payload. Timing starts at the actual request exchange. Scheduled p95 instead starts at the requested send time and includes result decoding. A new connection's admission interval starts at server accept and therefore includes the server's peer-check lane and time until the client sends its request. Reused admission starts at first read readiness. The shorter queue interval starts after authentication and frame parsing.

| Snapshot clients and mode | p50 | p95 | p99 | Max | Admission p95 / p99 | Queue p95 | Scheduled p95 | Completions/s range |
| --- | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| 6 paced connect | 1.195 | 2.612 | 5.694 | 34.713 | 1.745 / 4.140 | 0.027 | 7.387 | 99–99 |
| 6 paced reuse | 0.551 | 1.104 | 2.080 | 5.517 | 0.358 / 0.759 | 0.049 | 6.351 | 99–99 |
| 6 burst connect | 0.666 | 0.940 | 1.044 | 1.390 | 0.752 / 0.864 | 0.058 | — | 6,960–7,558 |
| 6 burst reuse | 0.119 | 0.157 | 0.226 | 0.313 | 0.054 / 0.091 | 0.034 | — | 24,615–25,610 |
| 24 paced connect | 0.894 | 3.378 | 26.832 | 34.871 | 2.112 / 16.075 | 0.152 | 16.429 | 905–906 |
| 24 paced reuse | 0.390 | 1.253 | 2.749 | 4.902 | 0.341 / 0.638 | 0.190 | 6.567 | 905–907 |
| 24 burst connect | 2.986 | 4.946 | 8.234 | 10.792 | 4.533 / 5.939 | 0.392 | — | 6,394–7,383 |
| 24 burst reuse | 0.922 | 1.659 | 2.134 | 2.531 | 0.744 / 0.871 | 0.190 | — | 16,045–17,295 |
| 100 paced connect | 27.751 | 47.050 | 67.984 | 80.163 | 24.112 / 33.828 | 3.842 | 235.171 | 2,234–2,622 |
| 100 paced reuse | 20.600 | 29.019 | 33.569 | 57.019 | 20.036 / 25.436 | 8.917 | 149.757 | 2,763–3,239 |
| 100 burst connect | 23.065 | 31.606 | 35.441 | 65.189 | 19.207 / 24.990 | 2.873 | — | 3,664–3,987 |
| 100 burst reuse | 18.813 | 28.757 | 32.744 | 37.262 | 20.951 / 27.763 | 8.824 | — | 4,343–5,016 |

**The 10,000/s snapshot target offered by the generator saturated the clients and runtime.** A stress response can meet the 50 ms p95 service target while the requested schedule slips by hundreds of milliseconds. At 100 clients, paced connect start lateness p95 reached 203.897 ms, reused 118.810 ms. These are synthetic full snapshots, a different load from 10,000 replaceable invalidations/s. Use compact changes and scoped reads. Do not advertise a 10 kHz snapshot service.

All 48 timed snapshot and discovery trials together reported 49,968 offers including setup, warmups and checks. All completed. Zero rejects, cancellations and unresolved work. High-water queue 28 and 1,138,957 outbound user-space bytes. Each process got service. CPU is a separate constraint from latency. New-connection snapshot bursts reached **294% of one core** on the small tier with four authentication lanes. Worst paced observer CPU by tier was 9.19/53.55/72.73% connect and 4.15/18.44/22.84% reuse. Worst observer lifetime physical peaks in those trials were 3.610/4.172/7.047 MiB across tiers. These are deliberate request floods. The event-only budgets below exclude continuously reconstructing and transmitting state to every requester.

#### Investigating admission misses

A paced snapshot with new connections missed the <1 ms p95 admission target in every ordinary and heavy repeat. Queueing by itself stayed below 0.153 ms p95 in these rows. The peer-check interval reached 1.454/1.387 ms p95 and 4.402 ms for the 24-client burst. It includes dispatch, Security.framework, login checks and collection of the decision. This is stage evidence, insufficient to assign all variance to one API. Reusing the authenticated socket met the admission thresholds across all ordinary and heavy snapshot repeats without skipping peer authentication. Keep the lease lifetime and operation caps. No positive credential cache across new connections.

To separate payload cost from opening a channel, we repeated with capabilities. Worst p95/p99/max for 6 paced clients was 3.345/54.394/292.667 ms connect, 1.348/2.587/17.293 reuse. For 24 clients it was 3.590/14.324/21.721 connect and 11.432/31.059/47.450 reuse. One of three ordinary connect trials missed 50 ms p99. The longest single reply occurred in another trial. One heavy reuse trial missed the admission budget at 1.543/13.669 ms p95/p99. During that trial start lateness p99 reached 29.3 ms. Attribution of the outliers is unknown.

**Independent [recheck](evidence/recheck.jsonl).** After the sustained tests ended, repeat the same discovery workload with identical binaries. Three further trials per condition. Pair each finished request's own accepted-to-dispatch, server authentication and queue intervals before aggregation. The residual is each admission interval minus its own authentication interval. It includes the remaining client handoff, decoding, scheduling and queue time. Reused samples have no further peer check on the same connection. Miss counts refer to individual requests at or above 1 ms. Quantiles and maxima are again the worst across three trials.

| Clients and connection | Timed reads | Elapsed p50 / p95 / p99 / max | Admission p95 / p99 | Residual p95 | ≥1 ms admission | ≥1 ms auth | ≥1 ms queue |
| --- | ---: | --- | --- | ---: | ---: | ---: | ---: |
| 6 connect | 3,006 | 1.144 / 2.870 / 6.562 / 25.363 | 1.555 / 3.853 | 0.232 | 432 | 262 | 1 |
| 6 reuse | 3,006 | 0.534 / 1.419 / 2.582 / 18.615 | 0.378 / 1.147 | 0.378 | 25 | — | 3 |
| 24 connect | 3,024 | 0.912 / 3.801 / 7.117 / 14.593 | 2.246 / 5.436 | 0.494 | 500 | 303 | 15 |
| 24 reuse | 3,024 | 0.536 / 3.112 / 8.149 / 15.536 | 1.163 / 6.066 | 1.163 | 161 | — | 103 |

All 12,252 offers including setup were admitted and completed, with zero rejection, cancellation or unresolved outcomes. No timed request reached 50 ms in this series. Retain the earlier p99 miss. All six new-connection trials missed admission targets. Auth accounted for at least half the interval in **870 of 932** new admissions at or above 1 ms. Two of three heavy reuse trials also missed admission. In that group 103 of 161 slow admissions spent at least 1 ms in the queue. Connection reuse limits peer-check cost. Bursty scheduling and cost per service turn remain relevant even on an established connection. Trace both before changing scheduling, security or the budget.

### Sustained observation and fan-out

[Active windows](evidence/active.jsonl). Ten independent 60 s measurements per tier with rotating start order. Start each observer and all clients anew, authenticate, await seeds, issue a warmup batch, settle 400 ms and sample the cohort. Inject 100 batches/s with 1/10/100 separate logical hints per batch. Stop the cost window before sampled drain and client teardown. Count outstanding hints at the first subsequent health read. Consumer metrics include all healthy clients and are outside the observer totals. Notices run from journal timestamp through reception and decode, including the warm-up and wind-down surrounding each measured window. These are software timestamps on synthetic data. They do not include a physical key, a native app or presentation.

Each row sums counts over ten windows. All time, footprint and resource columns below use the worst individual trial statistic unless marked median. Physical and RSS are end samples. Task mW is counter change in mJ divided by elapsed seconds, excluding clients. Whole-system power was not measured.

| Subscribers | Hints offered and received | Refreshes | Delivered changes | Observer CPU median / worst % | Max interrupts/s | Max physical / RSS MiB | Max task mW |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 6 | 60,000 | 2,397 | 28,980 | 1.415 / 1.494 | 3.567 | 3.500 / 8.922 | 2.961 |
| 24 | 600,000 | 2,400 | 116,160 | 2.462 / 2.554 | 3.600 | 3.766 / 8.281 | 6.323 |
| 100 | 6,000,000 | 2,397 | 483,000 | 6.858 / 7.031 | 3.583 | 4.891 / 9.312 | 23.371 |

| Subscribers | Delivery p50 | p95 | p99 | Max | Injection lateness p95 | Combined client CPU % | Combined client physical MiB |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 6 | 0.672 | 1.676 | 2.851 | 6.887 | 2.429 | 0.613 | 15.784 |
| 24 | 1.415 | 3.394 | 6.505 | 110.270 | 2.436 | 2.145 | 63.806 |
| 100 | 4.526 | 10.756 | 19.258 | 117.891 | 2.488 | 8.831 | 273.006 |

**No missing hints at the first post-window read.** Over all 30 windows the source supplied 6,660,000 hints, including 6,652,795 counted coalescences. Refreshes stayed below or at four per second on average. A replaceable hint is invalidation evidence, never an admitted action. Every watcher got one seed and all its changes. Within each trial all clients got equal counts. Across 628,140 delivered changes there were zero detected provider or client gaps. All 1,450 valid offers including setup, probes and watches were admitted and completed. Zero rejections, cancellations, undelivered or unresolved outcomes. Maximum buffered bytes 146,269.

The 2/6/15% observer CPU limits held. Worst observer lifetime physical peaks were 3.532/3.813/5.407 MiB. The maximum stress task estimate was below the 250 mW aim. Interrupt wakeups stayed under 0.036 per logical hint even in the least batched tier. This does not count all scheduling events. Ten ordinary trials met the 10 ms p95 change target from commit through decode. Maximum individual delays above 100 ms in heavier tiers warrant tracing. The client cohort is a material cost. Share sessions and cap subscribers. The harness pays for native processes, decodes and timing storage. A widget within one native shell should not need a process per subscription.

### Interactive reads during fan-out and a provider stall

In [18 additional trials](evidence/mixed.jsonl), combine a healthy subscriber cohort, one deliberately unread socket and three reusable authenticated clients asking for snapshot, status and health respectively. Each trial drives 10 s of the same hint rates. At 1 s, stall the synthetic provider. At 1.75 s, check status from a new client before releasing the stall. Healthy watchers remain through wind-down. All run on the production session and transport in an isolated namespace. No live WM traffic.

[Driver](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/bench/contention.py) spacing is 6 ms between the first reads, with periods of 500 or 20 ms per connection. Three runs at each rate per tier, reversing the rate order for the middle pair. The first 50 Hz sequence prompted this paired follow-up and counts once. Observer CPU includes injection handling and the three request streams, excluding clients. The cost interval includes 100 ms of initial scheduling lead-in through the post-injection health sample, approximately 10.1 s. Compare against the same 2/6/15% observer CPU envelopes for visibility. These short combined trials complement the 60 s event-only windows above.

For each cell except median CPU, take the worst individual trial statistic. Read and admission columns take the worst over all three actions as well. Each action has 20 samples per slow-rate trial or 500 at the higher rate. The stalled probe is a separate single cached read per trial. Notice p95 counts only the healthy watches.

| Healthy watchers | Reads/s per client | Observer CPU median / worst % | Read p50 | p95 | p99 | Max | Admission p95 | Stalled probe max | Notice p95 |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 6 | 2 | 1.791 / 1.868 | 1.040 | 1.748 | — | 2.266 | 1.005 | 1.793 | 1.520 |
| 24 | 2 | 2.850 / 2.939 | 1.357 | 2.376 | — | 3.400 | 0.965 | 1.949 | 4.637 |
| 100 | 2 | 7.651 / 7.744 | 5.577 | 8.507 | — | 10.030 | 0.733 | 1.752 | 10.325 |
| 6 | 50 | 6.368 / 6.548 | 0.545 | 1.564 | 7.599 | 135.512 | 0.335 | 1.675 | 1.935 |
| 24 | 50 | 8.651 / 8.681 | 0.581 | 1.794 | 2.893 | 9.291 | 0.332 | 3.792 | 3.791 |
| 100 | 50 | 16.150 / 16.274 | 0.836 | 5.114 | 9.809 | 50.734 | 0.473 | 6.904 | 16.755 |

The lower rate met the CPU envelope in **9/9** trials. The higher rate exceeded it in **9/9**. At the lower rate, one ordinary health run missed the admission target at 1.005 ms p95. Small-sample p95 is rank 19 of 20 here. One higher-rate ordinary run had an individual read above 135 ms. The injection scheduler itself was late by up to 111.827 ms across the series. A shared cause is unproven. Memory remained bounded in the sampled intervals, with a maximum observer footprint of 5.563 MiB at the end, 11.797 MiB RSS and 92,361 peak buffered bytes across all sessions.

All 14,040 timed reads completed. Of 14,965 offers including setup and watches, all admitted, 14,947 completed, 18 cancelled and undelivered, zero rejected or unresolved. Each unread socket reached its write deadline independently. Provider pauses from request to release measured 766–785 ms including the probe. All 18 probes saw stale, refreshing state, with one in flight. All 666,000 hints were accounted for, with 62,400 notices delivered to healthy watchers and zero detected source or healthy-client gaps.

**Operational conclusion.** Keep a single shared owner. Use bounded subscriptions, read through an existing lease on demand and avoid one poller per surface. The lower rate met the CPU budgets for these trials. A general upper bound remains unknown. Qualification should track useful updates per unit of CPU in addition to time to first reply.

## Failures that changed the design

[Exploratory data](evidence/exploratory.jsonl) are shorter controlled experiments on synthetic instances using earlier code. They justify a correction. They are not part of the promotion sample.

1. Rebuilding full views per subscriber under change pressure consumed 2.63/7.65/31.92% of a core and caused 9/269/2,004 gaps in five-second trials. Compact revision notices reduced this to 1.63/2.80/7.36% with zero observed gaps in the corresponding trials. The current consumer must fetch a snapshot for detailed state.
2. In a preliminary passive build a 100-client reused burst gave 215 completions and 785 explicit rejections. Only 75 clients got a completion. Rotating ingress in groups of 16 reached 260 completions across 97 clients. A larger kernel send buffer for authenticated large snapshots plus 16-item turns delivered 795–1,000 completions per 1,000 across twelve varied trials. A final eight-item turn with rotating ingress delivered 1,000/1,000 in each of twelve exploratory trials. This preserves a bounded write path and the original outcome reservation. High goodput at the expense of fair service was unacceptable. The full repeated measurements above use the corrected release.
3. Saturating all 32 ordinary reservations with pending provider waits could prevent cached service. Reserve at most 24 waits, six per process. Keep eight ordinary positions available. A stream setup denied before admission now has a bounded qualification-only retry. Retries remain counted. There is no silent retry of accepted work.
4. Initial sanitized multi-process tests were too slow during instrumentation startup to exercise the intended stall interval. The sanitizer lane now prewarms authenticated connections and checks the real timers. Missing allocator data under instrumentation is explicitly optional. Uninstrumented release measurements retain the separate process population.

No live frame deadlines, GPU budget under sustained allocation, physical input-to-presentation times, complete backend membership, direct whole-machine watt delta, instrumented allocations or replacement-hardware results are claimed. See [what to profile next](profiling.md).
