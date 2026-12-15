# R8 · In-memory execution, readback and rescue

**Offline result · 2026-12-15 Pacific.** The [executor design](../R1-review/executor.md) calls for independent placement verification and a recovery path that survives loss of the writer. The simulator exercises those transitions under one sequential owner. The [ownership decision](../../deltas/HAL-DELTA-0003.md) remains in force. The real desktop retains its existing writer.

## Transaction boundary

1. Keep the [platform image](../../../packages/simulator/Device.swift) separate from the confirmed [ledger](../../../packages/simulator/Ledger.swift). An immutable snapshot includes its cursor, source stamp, writer, topology and policy generations, quality, pending operations and quarantined spaces and outcomes. Only a complete synthetic seed can initialize this scope. R1 counts supply no instances.
2. Translate the planned desktop into a [scene](../../../packages/simulator/Scene.swift). Each window carries a login, epoch, generation, numerical alias, PID and process birth. Presentations carry exact display lifetimes and integer backing pixels. Reject duplicate aliases, stale lifetimes, inconsistent process births, impossible visibility and invalid frames. A suspended window has no display. A simulation tag represents the physical side of a workspace transfer. Actual macOS has no such attestation of a Halcyon workspace.
3. [Prepare](../../../packages/simulator/Executor.swift) against the original cut. Reserve an increasing operation ID in the caller. A prepared command is inert. The authority owner reviews the complete edit set and binds issuance to the current grant. Recheck the writer, input cut, lifetimes, disjointness and physical preimages at issue. The single synchronous owner serializes this boundary. R8 never authenticates a client or grants foreground authority. R2 owns the identity, grant, disclosure, terminal receipt and revocation controls.
4. Keep an undo image before the first write. Compare each postcondition, including unaffected rows, against the independent keyed image. Only a match commits the proposed scene. A transfer appears in one record with both old and new homes. No simulated effect can activate an app or move the pointer.
5. Under uncertainty keep the previous confirmed rows and mark coverage partial. `pending` identifies live delayed operations. `quarantined` holds terminal `diverged` or `effectUnknown` outcomes until recovery. These are full-trust internal details. External receipt history belongs to the authority owner. Recovery can append fresh evidence without changing the meaning of an earlier receipt.

| Injected behavior | Observed consequence |
| --- | --- |
| Reply without applying an edit | The mismatch diverges even with an acknowledgement |
| Apply a prefix or only the new size | A changed row is observable immediately. No partial membership transfer commits |
| Apply, then suppress the acknowledgement | Independent readback can still verify the issued operation |
| Withhold acknowledgement and evidence | Expose `effectUnknown`. Only the test witness can inspect what happened behind that fault |
| Delay until explicit settlement | Unrelated owner work can commit. Merge only the delayed edits after a fresh fence and readback |
| Abandon after issue, revoke, lose source continuity or crash | Record uncertainty and neutralize the continuation. A late callback cannot send again |

The owner must route a grant loss through `abandon` at the authority fence, or invalidate the entire policy. A delayed handoff has already crossed the synthetic issue boundary. Cancellation cannot retroactively establish that no effect occurred. The simulator rejects overlapping workspace, alias, conflicting process-birth and visible-display changes. It refuses topology changes with held work. This conservative rule allows a disjoint owner tree on the primary display to continue while an agent on another display is stalled. An optional explicit workspace set must cover both sides of every change. This lets repeated owner navigation advance intent with an empty geometry diff while a different workspace is blocked. Every unresolved space stays excluded from verification of unrelated edits. A source gap blocks all issue until a full owner-confirmed reseed.

## Continuity and independent recovery

The [continuity checks](../../../tests/simulator/Continuity.swift) seed at 40, publish a two-sided transfer at 41, omit 42 and deliver 43. The replica freezes at 41. A new atomic seed at 45 resumes delivery. Record 46 arrives contiguously with a source gap and stale coverage. A matching inventory and a new source epoch restore coverage. Duplicate records are idempotent. Wrong login context, restart, future cursors, eviction and an oversized publication require a new seed. Restricted consumers require R2's separate authorized stream.

Bounds are 64 displays, 16,384 managed rows, 32 outstanding or quarantined transactions and 32,768 before/after edits across those transactions. Internal history keeps 32 events by default, configurable from 1 to 128, with a second cap of 8,192 combined edit, display and status rows. An oversized event forces a gap. The simulator keeps generation watermarks instead of a growing list of retired aliases. Generations increase across each resource kind. Renumbering a still-live attachment preserves its identity.

The [recovery path](../../../packages/simulator/Recovery.swift) invalidates the old writer generation before changing authority. A competing writer, failed stop or simulated crash blocks takeover until explicit stop evidence arrives. Exclusive rescue can compensate an exact preimage or a verified reversible placement. It can restore deliberately parked windows from saved visible states before returning authority to the reference writer. It never recreates a closed window, closes an unexpected arrival, overwrites a conflicting manual edit or silently resumes a lost allocation. Ambiguity leaves the domain without an active writer pending explicit adoption. An independent readback precedes rescue release and successor acquisition.

[Execution tests](../../../tests/simulator/Execution.swift) and [recovery tests](../../../tests/simulator/Recovery.swift) cover acknowledgement and readback disagreement, changed identities, owner progress under contention, stale issue, late resolution, crash during parking, blocked takeover and rollback with unchanged siblings. The repeated oracle checks 512 mixed operations, stale reissues and two replica barriers per step. Debug, release, Address Sanitizer and Thread Sanitizer runs passed separately. These tests use one sequential state owner. They provide no race or lifetime guarantee for a future asynchronous platform adapter.

## Standalone measurements

Apple M5, 16 GiB, macOS 26.6.2 arm64, Swift 6.3.3, SDK 26.5, optimized SwiftPM build. [Workload](../../../tests/simulator/Benchmark.swift) and [process counters](../../../tests/metrics/TaskSample.swift). Three process runs, each with 50 warmups and 1,000 timed commits per row. All 18,000 measured offers issued and verified. Zero rejections, cancellations, timeouts or unknown outcomes in these synchronous timing loops. Values are the worst per-run nearest-rank percentiles and maxima. The largest p95 for two adjacent clock reads was 42 ns. Timing includes measurement overhead.

| Windows and change | Prepare through commit µs · p50 / p95 / p99 / max | p95 µs · prepare / issue with verification / separate full read | CPU ms per 1,000 | End footprint / RSS MiB |
| --- | --- | --- | --- | --- |
| 30 · resize pair | 12.1 / 15.5 / 17.0 / 26.5 | 10.2 / 5.2 / 4.7 | 18.3 | 1.92 / 6.53 |
| 30 · fold or reconnect | 17.3 / 20.8 / 22.2 / 30.6 | 10.8 / 10.6 / 3.3 | 22.3 | 2.42 / 7.06 |
| 150 · resize pair | 35.0 / 37.1 / 38.0 / 54.8 | 24.8 / 11.7 / 13.1 | 51.6 | 2.69 / 7.33 |
| 150 · fold or reconnect | 71.5 / 76.9 / 83.8 / 204.9 | 38.4 / 38.8 / 13.5 | 88.3 | 4.59 / 9.23 |
| 1,000 · resize pair | 222.8 / 242.0 / 267.5 / 384.1 | 164.9 / 79.3 / 150.5 | 385.1 | 4.61 / 9.25 |
| 1,000 · fold or reconnect | 486.2 / 515.4 / 751.2 / 1241.1 | 252.9 / 271.8 / 146.3 | 636.5 | 8.41 / 13.05 |

The local case edits two rows. The topology case changes every row, folding a synthetic external workspace into a hidden owner slot, then reconnecting the same number with a new generation. Full scene validation and verification still scale with inventory size. Wall intervals begin with a prepared input image, include validation, diff, simulated issue, comparison and ledger publication, and end before materializing a separate sorted witness. Batch CPU includes fixture creation, the extra witness and assertions. Peak process footprint reached 8.41 MiB including the harness. Warm-to-final physical growth was at most 416 KiB. No interrupt or package wakeup increments occurred during these short active batches. Sampling live heap blocks cannot establish allocation rates or long-term retention.

These timings exclude R7 computation, R2 admission, presentation, queueing, external applications and real OS calls. The [existing targets](../G0.T/budgets.md) remain unchanged. Standalone execution cannot qualify whole-suite latency, idle wakeups, real display attribution, crash persistence, external writer exclusion or a working accessibility mechanism. The synthetic supervisor retains in-memory evidence across modeled failures. A real deployment still needs an independent supervisor, bounded durable undo data, fresh identities and a separately authorized recovery trial.

## Reproduce from the repository root

```sh
for config in debug release; do
  xcrun swift build -c "$config" --product halcyon-simulator-check \
    -Xswiftc -strict-concurrency=complete -Xswiftc -warnings-as-errors
  ".build/$config/halcyon-simulator-check"
done
for mode in address thread; do
  xcrun swift build -c debug --scratch-path ".build/r8-$mode" --sanitize "$mode" \
    --product halcyon-simulator-check -Xswiftc -strict-concurrency=complete -Xswiftc -warnings-as-errors
  ".build/r8-$mode/debug/halcyon-simulator-check"
done
for run in 1 2 3; do .build/release/halcyon-simulator-check benchmark; done
```
