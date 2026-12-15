# R2 · Scoped delegation and verifiable outcomes

**Offline evidence · 2026-12-15 · owner acceptance pending.** The [worked schedule](../R1-review/delegation.md) now runs against the same Swift broker used by the preview. The qualification sink uses typed, content-free in-memory records. No connection, live app, keystroke, display API or external permission is involved.

## Authority and receipts

- [Authority](../../../packages/delegation/Authority.swift) binds the fixture principal to a broker incarnation, login, project, task, attempt and transport session. The owner issues a single-use enrollment record. A channel has a private, process-local identity witness, a generation, a half-open lifetime and a fixed set of permissions. A second broker with identical numbers cannot accept those objects. Only the owner selects a lease from the trusted workspace ledger. Each lease covers an exact allocation, display attachment, workspace generation and owned windows with process ID, birth, epoch and generation. Simultaneous claims about one PID must agree on process birth, even across leases. No two active grants can own the same principal, channel, allocation, screen, workspace or window.
- [Broker](../../../packages/delegation/Broker.swift) runs on the sequential owner. The caller advances the injected clock before each turn and applies invalidations before admission or dispatch. A channel permits a subset of background operations. Global activation, focus, pointer, typing, clipboard and capture are ineligible even at enrollment. Owner intent invalidates foreground tickets separately. The final gate checks the channel, current resource set, host permission, availability, revision, operation and exact set of leaves touched by the planner. Only then may the synchronous, nonescaping handoff enter the synthetic sink. Keep slow work outside that boundary.
- Reservation precedes admission. The local retry key increases within a channel. The operation ID combines grant generation and key. An exact duplicate can identify a retained outcome only with receipt access. An evicted key stays unusable. Scope, input revision, targets, cause, deadline, issue, acknowledgement, independent verification and delivery are distinct in the owner record. Acknowledging transport never verifies the effect. A client lookup returns only its own key, action, status and reason. Wrong-scope and nonexistent receipts yield the same response.
- Revocation removes the grant before cleanup. An unissued reservation ends cancelled. An outstanding issue ends `effectUnknown` and its targets enter quarantine, including across re-enrollment. Only the recovery owner may clear an exact target following newer independent evidence for the same channel witness, operation ID and action. Layout and document revisions cannot substitute for each other. Reconciliation preserves the original receipt. Charge quarantine capacity at admission. Exhaustion refuses additional work without forgetting uncertainty.
- [Feed](../../../packages/delegation/Feed.swift) filters before caching or sequencing. Hidden activity cannot advance another stream. Missing or regressing scoped observations close the affected channel. A lost revision produces a sticky gap and requires another seed. The encoder and writer recheck authorization, retention and ticket identity independently. A gap after a partial write closes the channel. Old callbacks hold no payload. Bytes already handed off cannot be recovered. A widget is one text node with a maximum of one update per 100 ms tick.

| Bound | Limit |
| --- | --- |
| Active grants | 100, one per principal |
| Scope | 1,024 exact instances per grant |
| Work | Two nonterminal operations per grant, at most one per target |
| Audit | All pending reservations plus 256 terminals in an owner ring |
| Client retry | Per active grant, up to 16 terminal records or 1,024 target references, whichever fills first. Activity on a different grant cannot evict them |
| Simultaneous uncertain and reserved targets | 4,096 total |
| Stream and output | One stream per grant, eight retained changes, four frames of ≤64 KiB each |
| Widget | One private text node of ≤16 KiB per grant |

The identity issuer, callbacks and clock are trusted test boundaries. Real enrollment still requires separate agent authentication, an authenticated connection bound to that identity, explicit owner delegation and host permission evidence. A signed binary or a same-user shell cannot supply that isolation. A live implementation would also need suspend-inclusive expiry, durable recovery of uncertain issues, a fence at the last irreversible send and enforcement of resource ownership through every adapter. These fixtures confer no live rights.

## Reproduction

The measured broker, driver and counter sources match `b6ad025f4704bdcfc2d4a36de8bca16317de08d1`. Measurements came from a target-only build in the working checkout. Run from the repository root. The check uses its own target without the observation runtime.

```sh
export MACOSX_DEPLOYMENT_TARGET=26.0
for mode in debug release; do
  xcrun swift build --disable-automatic-resolution --disable-dependency-cache \
    --scratch-path .build/r2dev -Xswiftc -warnings-as-errors -Xswiftc -strict-concurrency=complete \
    -c "$mode" --product halcyon-delegation-check
  .build/r2dev/"$mode"/halcyon-delegation-check
done
.build/r2dev/release/halcyon-delegation-check trace
for trial in 1 2 3; do .build/r2dev/release/halcyon-delegation-check benchmark; done
```

## Functional results

Debug and optimized release passed. Separate processes produced byte-identical [A7 traces](../../../tests/delegation/Trace.swift) with SHA-256 `29579152f0897aa9fa368c2029412b62d42ae083ad0f9460ffeb06ce9cb7e8d9` including the summary and newline. Each of 120 content-free owner ordinals reached the expected editor once. Each tick matched a control on the primary tree, workspace, foreground application, key window, pointer, clipboard count and keyboard route.

| Tick | Observed |
| --- | --- |
| 0–4 | A7 enrolls in login L3 for J/T/4, session U. One encoder stalls and one frame remains partially sent |
| 5–11 | Layout issued at 5. Independent readback verifies the left half at 6. Owner input supersedes a foreground ticket at 8 |
| 12 | Global typing denied before reservation |
| 15–25 | Edit issued without acknowledgement. Layout of Y waits at the final fence. Two reservations, two pending frames, 15 encoded bytes remaining |
| 26–31 | Revoke cancels Y and records X as uncertain. Widget, reservations and frames clear. Late acknowledgement, stale verification, deferred sends and a new offer fail |
| 32–60 | A9 and B obtain separate seeds. No old cursor, callback or receipt follows either |
| 61–120 | New evidence clears quarantine. The original unknown receipt remains. No active grant, pending work or stale issue survives |

Five effect offers produced two denials, three admissions and two issues. Terminal outcomes were one verified, one unknown and one cancelled. No reservation remained unsettled. A separate successful run verified 99 background edits during 120 owner turns and expired the grant at tick 100. [Dispatch controls](../../../tests/delegation/Fences.swift) test both sides of seven barriers including equality at expiry, suspend, disconnect, cancellation and display loss. [Delivery and capacity checks](../../../tests/delegation/Delivery.swift) cover resource turnover, stale keys, gaps, cross-scope replay, backlog, partial writes, rate limits, retention and 4,096 quarantined targets. The functional pressure run held 200 reservations and 400 frames across 100 peers.

## Separate R2 measurements

These are earlier component trials. Use the [integrated review measurements](performance.md) for the current implementation, including the repeat runs of this component.

Measured on Apple M5, 16 GiB, macOS 26.6.2 (25G83), arm64, Swift 6.3.3, Swift 6 mode, SDK 26.5. The [pressure driver](../../../tests/delegation/Pressure.swift) keeps every synthetic peer at two reservations, one issued, and four queued frames. Each turn rejects excess work, invalidates a pending foreground ticket, delivers an owner ordinal, cancels and refills a second peer, revokes the first, rejects the stale callback, reconciles and replaces the peer. These are deterministic interleavings on one state owner. The short, unpaced test measures gate overhead under bounded pressure. It cannot estimate physical input, arbitrary concurrent OS calls, rendering or scheduler latency.

Three serial optimized runs per tier each used 100 warmups and 512 measured turns. Each cell gives the worst trial's nearest-rank **p50 / p95 / p99 / maximum in nanoseconds**, maximized separately per statistic. A back-to-back `CLOCK_UPTIME_RAW` pair measured 0 / 42 / 42 / 42 ns. Timings include that cost. Interpret sub-microsecond deltas with care.

| Interval | 6 grants | 24 grants | 100 grants |
| --- | --- | --- | --- |
| Owner arrival through delivery, including one preceding busy offer and a saturated frame request | 334 / 416 / 417 / 4709 | 375 / 416 / 458 / 1042 | 334 / 375 / 417 / 750 |
| Same arrival to attention invalidation | 333 / 375 / 417 / 4667 | 333 / 375 / 417 / 917 | 333 / 375 / 417 / 583 |
| Cancel unissued work | 500 / 584 / 666 / 791 | 500 / 709 / 833 / 9791 | 416 / 542 / 625 / 1167 |
| Revoke trigger to closed gate | 125 / 167 / 167 / 209 | 125 / 250 / 291 / 333 | 84 / 166 / 208 / 292 |
| Fence to completed cleanup | 1083 / 1208 / 1250 / 5375 | 1083 / 1333 / 1458 / 6375 | 875 / 1041 / 1125 / 1792 |
| Held reservation to revocation | 10917 / 11375 / 15167 / 59584 | 13084 / 13958 / 16500 / 44167 | 21625 / 22708 / 23333 / 54459 |
| Successful offer to issue of replacement work | 1167 / 1250 / 1292 / 1541 | 1208 / 1292 / 1542 / 15084 | 1167 / 1250 / 1375 / 5667 |

The simulated invalidation path met the [5 ms p99 aspiration](../G0.T/budgets.md). No grant issued stale work. The replacement timing covers admitted issues only. Totals per trial below include setup, warmups and final suspension. This fault workload deliberately suppresses all verifying observations until after revoke. Every issue terminated unknown and was subsequently reconciled. Every other admission terminated cancelled. There were zero verified, duplicate and unresolved outcomes.

| Peers | Offered | Denied | Admitted | Issued and unknown | Cancelled |
| --- | ---: | ---: | ---: | ---: | ---: |
| 6 | 2,460 | 612 | 1,848 | 618 | 1,230 |
| 24 | 2,496 | 612 | 1,884 | 636 | 1,248 |
| 100 | 2,648 | 612 | 2,036 | 712 | 1,324 |

[Process counters](../../../tests/metrics/TaskSample.swift) bracket only the measured turns. Values are maxima across the three trials per metric. The process includes the driver, synthetic grants and buffered frames. Both interrupt and package wakeup deltas were zero in these short active windows. Live heap statistics measure retained blocks and bytes. Allocation churn, sustained retention, idle cost and whole-suite energy require separate evidence.

| Peers | Wall / CPU ms | Peak physical bytes | End RSS bytes | Physical increase bytes | Live block / byte increase |
| --- | --- | ---: | ---: | ---: | --- |
| 6 | 5.614 / 5.618 | 2,572,648 | 7,290,880 | 81,920 | 0 / 0 |
| 24 | 6.761 / 6.754 | 2,736,488 | 7,487,488 | 16,384 | 204 / 16,320 |
| 100 | 11.103 / 11.096 | 3,588,456 | 8,339,456 | 16,384 | 0 / 0 |
