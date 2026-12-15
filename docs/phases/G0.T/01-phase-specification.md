# G0.T · Technology selection and architectural qualification

[Review](README.md) · [Decision](06-gate-decision.md)

**Objective.** Select one production stack on complete-system evidence before authorizing [R1](roadmap.md). Reconcile [HAL-SPEC-0001](../../../SPEC.md), preserve [P0 evidence](../../discovery/README.md), update the [decision register](disposition.md) and test where sovereignty, graphical concurrency and remote reach change the technology choice.

## Required questions

- Can Swift, Rust and a narrow hybrid preserve equivalent graph and geometry semantics when exercised through the native host? Where do allocation, contention, scheduling, serialization and delivery dominate?
- Can the system expose verified, cancellable operations to multiple independent owner and agent clients while retaining one writer, bounded cost, revocation and recovery?
- Which [capabilities](sovereignty.md) are worth owning even when a vendor performs adequately? Which app, HID and system responsibilities remain delegated or constrained?
- What is credible in a shared login, a virtual display or a remote tmux session? What must still be measured safely?

## Boundaries

Allowed here are specification work, source research, read-only local checks, scratch executables, offline modeling and non-disruptive experiments. No production targets, bindings, services, remote listener, real control authority, permission grant, installation, handler change, live overlay, competing WM, new display, protected-system change or vendor removal. No scheduling or unattended monitor.

Deliver a [proposed stack](../../decisions/HAL-ADR-0001.md), [representative lab](lab/README.md), [results](performance.md), [budgets](budgets.md), [process and repository design](architecture.md), [graphics](graphics.md) and [remote](remote.md) supplements, explicit [traceability](02-contract-bundle.md), dependencies and a reversible plan. Correctness, security, compatibility, recovery and license failures override preference scores.
