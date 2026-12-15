# P0.4 · Layout planner in shadow mode

Predict placements and transfers without changing the live layout.

**Planned** · Prior gate G0.3 · Review pending

## Scope

Replay synthetic trees and compare computed geometry to observed layouts. AeroSpace and the current helpers remain the only writers. Persist no live inventory.

## Qualification

Test tall and wide splits, nested neighbors, a close under solo, a pointer crossing screens, display loss and out-of-order focus. Verify unaffected branches remain stable.

## Recovery

Stop collecting observations. No layout reconstruction should be needed.

## Decision for review

Choose acceptable frame error and the failure threshold that warrants a backend change.

## Phase package

- [Contract bundle](02-contract-bundle.md)
- [Implementation report](03-implementation-report.md)
- [Delta register](04-delta-register.md)
- [Verification evidence](05-verification-evidence.md)
- [Gate decision](06-gate-decision.md)
