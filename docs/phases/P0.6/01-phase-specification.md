# P0.6 · Daily-driver qualification

Qualify the selected combination of native and retained components.

**Planned** · Prior gate G0.5 · Review pending

## Scope

Document packaging, startup, observability, fallback and a staged migration. Only retire an existing helper when its successor passes the agreed tests.

## Qualification

Run the accepted workload across restarts, sleep, clamshell, display changes and application failures. Measure latency, CPU, memory and crash rate. Rehearse the rollback on the target machine.

## Recovery

Disable Halcyon startup, stop its writers and restore retained components from the verified prior configuration.

## Decision for review

Set the soak duration, supported devices and cutover criteria.

## Phase package

- [Contract bundle](02-contract-bundle.md)
- [Implementation report](03-implementation-report.md)
- [Delta register](04-delta-register.md)
- [Verification evidence](05-verification-evidence.md)
- [Gate decision](06-gate-decision.md)
