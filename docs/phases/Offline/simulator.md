# R8 · In-memory execution, readback and rescue

**Offline result · 2026-12-15 Pacific.** The [executor design](../R1-review/executor.md) calls for independent placement verification and a recovery path that survives loss of the writer. The simulator exercises those transitions under one sequential owner. The [ownership decision](../../../deltas/HAL-DELTA-0003.md) remains in force. The real desktop retains its existing writer.

## Transaction boundary

1. Keep the [platform image](../../../packages/simulator/Device.swift) separate from the confirmed [ledger](../../../packages/simulator/Ledger.swift). A process-local witness distinguishes a new producer even if its seed and every numeric counter match an earlier run. The witness participates in cursor and fence equality, delayed completion and writer transfer. An immutable snapshot includes its cursor, source stamp, writer, topology and policy generations, quality, pending operations and quarantined spaces and outcomes. Only a complete synthetic seed can initialize this scope. R1 counts supply no instances.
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

### PID reuse regression

An adversarial replay on `62c25cad7a05eb74f01df1e8c0697684559e6523` exposed an order-dependent defect. One workspace had an unconfirmed addition for the same application as a confirmed sibling on another display. Closing that sibling and introducing a new process birth under the same PID could pass if the arrival sorted before the closure. The edit now fails with `invalidLifetime` in both orders. An independently observed replacement with a new window generation can be explicitly adopted. The [lifetime regression](../../../tests/simulator/Continuity.swift) covers both orders with and without the other transaction. The measurements below were repeated after the fix.

## Standalone measurements

These are earlier component trials. Use the [integrated review measurements](performance.md) for the current implementation, including the repeat runs of this component.

Apple M5, 16 GiB, macOS 26.6.2 arm64, Swift 6.3.3, SDK 26.5, optimized SwiftPM build. [Workload](../../../tests/simulator/Benchmark.swift) and [process counters](../../../tests/metrics/TaskSample.swift). Three process runs, each with 50 warmups and 1,000 timed commits per row. All 18,000 measured offers issued and verified. Zero rejections, cancellations, timeouts or unknown outcomes in these synchronous timing loops. Values are the worst per-run nearest-rank percentiles and maxima. The largest p95 for two adjacent clock reads was 42 ns. Timing includes measurement overhead.

| Windows and change | Prepare through commit µs · p50 / p95 / p99 / max | p95 µs · prepare / issue with verification / separate full read | CPU ms per 1,000 | End footprint / RSS MiB |
| --- | --- | --- | --- | --- |
| 30 · resize pair | 9.2 / 15.6 / 15.8 / 25.4 | 10.4 / 5.3 / 4.4 | 16.2 | 1.88 / 6.48 |
| 30 · fold or reconnect | 20.2 / 24.2 / 27.0 / 31.9 | 12.6 / 11.7 / 3.5 | 25.1 | 2.34 / 6.98 |
| 150 · resize pair | 35.9 / 39.7 / 41.5 / 58.8 | 27.1 / 12.3 / 14.3 | 53.8 | 2.64 / 7.28 |
| 150 · fold or reconnect | 74.0 / 77.8 / 80.8 / 97.1 | 39.0 / 39.0 / 13.9 | 89.8 | 4.31 / 8.94 |
| 1,000 · resize pair | 225.5 / 236.3 / 258.5 / 284.5 | 157.8 / 76.5 / 145.5 | 387.4 | 4.34 / 8.97 |
| 1,000 · fold or reconnect | 482.3 / 520.6 / 539.0 / 708.6 | 253.8 / 271.0 / 145.7 | 637.5 | 8.17 / 12.81 |

The local case edits two rows. The topology case changes every row, folding a synthetic external workspace into a hidden owner slot, then reconnecting the same number with a new generation. Full scene validation and verification still scale with inventory size. Wall intervals begin with a prepared input image, include validation, diff, simulated issue, comparison and ledger publication, and end before materializing a separate sorted witness. Batch CPU includes fixture creation, the extra witness and assertions. Peak process footprint reached 8.17 MiB including the harness. Warm-to-final physical growth was at most 464 KiB. No interrupt or package wakeup increments occurred during these short active batches. Sampling live heap blocks cannot establish allocation rates or long-term retention.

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
