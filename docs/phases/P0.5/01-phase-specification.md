# P0.5 · Window backend decision and trial

Decide whether retaining AeroSpace, adapting upstream or implementing a backend best serves measured needs.

**Planned** · Prior gate G0.4 · Review pending

## Scope

Record an architecture decision. If a replacement is justified, qualify a contained trial with a single writer and a recovery shortcut independent of that writer. No automatic login cutover.

## Qualification

Compare stalls, focus correctness, floating dialogs, inaccessible apps, loss of permissions and recovery after forced service exit. Prove the previous writer is stopped before enabling its replacement.

## Recovery

Stop the trial writer, verify exit, restore AeroSpace and reconcile a fresh window inventory.

## Decision for review

Choose the backend and whether a controlled trial is justified.

## Phase package

- [Contract bundle](02-contract-bundle.md)
- [Implementation report](03-implementation-report.md)
- [Delta register](04-delta-register.md)
- [Verification evidence](05-verification-evidence.md)
- [Gate decision](06-gate-decision.md)
