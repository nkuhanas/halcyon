# G0.T · Scope and evidence trace

[Master requirements](../../../SPEC.md#4-behavioral-requirements) · [Model and execution](architecture.md) · [Historical P0.0 contracts](../../../contracts/README.md) · [Evidence register](05-verification-evidence.md)

No new production schema or external wire API is frozen at this gate. Use the P0.0 draft only for replay. The [scope](01-phase-specification.md), [decision register](disposition.md), [stack](../../decisions/HAL-ADR-0001.md), [budget proposals](budgets.md) and [roadmap](roadmap.md) are reviewed together. Positive and negative cases below describe obligations. Evidence indicates how far they have actually been exercised.

| Requirement | Positive case | Failure or denial | Current evidence and remaining gate |
| --- | --- | --- | --- |
| HAL-01 | One session owns observations | Duplicate collectors or write reachable from a read | [Process design](architecture.md), R1 audit, R8 handoff |
| HAL-02 | Epoch-bound fresh projection | Late result, missing field or subscriber gap | [Original trace](../../../contracts/examples/observations-v1.json), [events](evidence/events.jsonl), R1 reconnect |
| HAL-03 | 20 owner slots plus dynamic allocation | Disconnected or ambiguous role | [Provider pair](evidence/provider.jsonl) checks owner names and read syntax. [Subscription](evidence/subscription.json) and [extra-name cases](evidence/scenarios.json) constrain R1 mapping and R8G loss |
| HAL-04 | Exact physical mapping and newest intent | Repeated navigation during launch, Moonlight owns keyboard | [P0 transport](../../discovery/evidence/reference.md), [policy examples](lab/scenarios.py), R4 and R9 hardware |
| HAL-05 | Stable split and solo restore | Invalid sibling, infeasible geometry, stale anchor | [Independent reference](lab/oracle.py), [minimum-size example](evidence/scenarios.json), R7 full parity |
| HAL-06 | Place the right instance | Refuse stale target and unauthorized escalation | [P0 causal study](../../discovery/P0-05-feasibility.md), R4 and R9 |
| HAL-07 | Redacted evidence and rescue | Unresponsive provider, leaked child, broken rollback | [Circuit](lab/Circuit.swift), R1 stop and R10 recovery |
| HAL-08 | Scoped action, observed outcome | Deny forged identity, cancel queued work, preserve uncertainty | [Peer trial](lab/Peer.c), [scenario outcomes](evidence/scenarios.json), R1–R2 principals |
| HAL-09 | Exact Yazi tab and hover | Peer reuse or inactive tab loaded elsewhere | [Yazi study](../../discovery/yazi-first.md), R3 isolated reveal |
| HAL-10 | Allocation-local effect overlaps owner task | Display loss, foreground contention, unexpected pixels | [Graphical trial](graphics.md), R8G live acceptance |
| HAL-11 | Reconnect to same task and cursor | Reused tmux ID or revoked task proof | [tmux](evidence/mux.jsonl), [framing](lab/scenarios.py), R2S/R2R |
| HAL-12 | Scoped rail update | Pixel drift, invisible redraw, leaked grant | [Offscreen evidence](evidence/shell.jsonl), R6 visible behavior and expiry |
| HAL-13 | Explain available machine capability | Denied OS capability or incompatible dependency | [Coverage](sovereignty.md), R5 and R9 per domain |
| HAL-14 | Comparable work at all tiers | Drops, starvation, retention and saturation | [All series](evidence/metrics.csv), [sweep](evidence/sweep.jsonl), [fairness](lab/admission.py), R1 then sustained R10 |
| HAL-15 | Reproducible toolchain and release | Import unavailable, missing signer, corrupted rollback set | [CLI bundle trial](lab/workflow.sh), [clean builds](evidence/builds.json), R10 upgrade, signing and rollback |

The verifier checks coverage, hashes, redacted aggregates and selected offline semantics. It cannot independently prove an external source, an OS grant, a real user's gestures, a deployed build or owner approval.
