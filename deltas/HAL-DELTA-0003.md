# HAL-DELTA-0003 · D24 · Native Swift window management

- **Status:** applied

**Owner decision · 2026-12-14 Pacific (2026-12-15 UTC)**

Reviewed R1 baseline `4d6c1a679602f33092754dc827a69ad20b6e5b0b`. R1 acceptance remains pending. [Corrective candidate and review](../docs/phases/R1-review/README.md).

Halcyon will implement and maintain its own native Swift window manager within the desktop-suite monorepo. The owner selected **S4 for both policy and execution**. Control of membership, semantics, observation, failure recovery and releases justifies the engineering commitment. Close the AeroSpace fork, vendoring, incorporation and maintained-derivative paths. No other upstream WM derivative is a production alternative. AeroSpace remains the current writer, a behavioral reference, a temporary passive provider and an independent rollback option during migration. Upstream designs may inform clean implementation and compatibility tests. Keep source provenance clear.

## Controlling change

Apply this record over [D13](../docs/phases/G0.T/disposition.md), the [sovereignty matrix](../docs/phases/G0.T/sovereignty.md), [R8](../docs/phases/G0.T/roadmap.md), section 6 of the [frozen specification](../SPEC.md) and any earlier recommendation for a derivative. Retain their original text, hashes, comparisons and measurements. Other accepted directions stand.

| Prior entry | Current migration state | Superseding decision and exit condition |
| --- | --- | --- |
| D13 · S3–S4 execution | AeroSpace owns desktop effects | S4 native Swift execution. No vendor feature, benchmark or schedule automatically reopens source adoption |
| C01 · WM | S1 vendor and existing helpers, passive R1 reader | Own the WM, recovery and reconciliation. Preserve independent recovery through qualification |
| C02 · derivative trial | No fork | Closed. No patch train, copied implementation, redistributed WM or competing challenger |
| C03 · native execution | No Halcyon writer | Selected path. R7 pure planning first, then separately qualified R8 native adapter |
| C08 · geometry and movement | Existing scripts over AeroSpace | S4 deterministic plan and S4 actuator. Verify the exact instance and actual frame separately from activation |
| R8 · backend comparison | No trial approved | Replace the derivative comparison with native executor, single-writer handoff and recovery gates. Retain compatibility, resource and rollback tests |

This supersedes the maintained-derivative alternative in the Window management row of [HAL-ADR-0001](../docs/decisions/HAL-ADR-0001.md). Preserve the rest of [D23 acceptance](../docs/phases/R1/01-phase-specification.md). Use Swift 6.3.3, Swift 6 mode, strict concurrency, SwiftPM, one sequential state owner with bounded ingress, supervised platform adapters, native presentation and one release lifecycle. macOS retains WindowServer, native Spaces, permission and application constraints. Halcyon owns its logical workspace ledger. This decision creates no OS entitlement.

## Scope and compatibility

- **This pass** covers R1 fixes, isolated regression and measurement, documentation and owner review. [R1-D01](../docs/phases/R1/04-delta-register.md) governs every production read, including `--fresh`, retries and cold startup. Preserve incomplete membership. No hidden layout queries or fallback command path. Keep historical probes offline.
- **Proposed next** after explicit review is the [R7 fixture planner](../docs/phases/R1-review/native-wm.md#r7--first-native-wm-slice) as the first native WM code. [R2 delegation](../docs/phases/R1-review/delegation.md) is independently reviewable. Neither has been authorized or implemented here. R7 needs no grant engine, live WM or shell. R8 requires both authority and placement qualification before any execution.
- **Unchanged** are the owner's physical chords, two ten-slot banks, Yazi-first workflow, agent and human resource semantics, read-only recovery and [performance targets](../docs/phases/G0.T/budgets.md). Preserve specialized tools and ordinary browsers. [Suite migration](../docs/phases/R1-review/suite.md) separates ownership transfers and retirement of Firefox PWA infrastructure from user data.
- **Still gated** are activation, competing WMs, desktop effects, hotkey or association changes, capture, input, display trials, permissions, installation, persistent services and remote exposure. No macOS protection change. Keep emergency access outside the suite.

Native ownership adds the cost of application exceptions, identity uncertainty, OS updates, restoration and continued compatibility testing. A stalled migration keeps the existing writer operational. Roll back a failed trial only after fencing the new writer and reconciling its effects. Reopening the ownership choice requires a later explicit owner decision.

The corrective implementation is `8349b00c293617a713d9d0620fdb57671f66d586`. See the [evidence and reproduction instructions](../docs/phases/R1-review/qualification.md). Identify the decision package with `git log -1 --diff-filter=A --format=%H -- docs/deltas/HAL-DELTA-0003.md`. Record any R1 disposition against the full reviewed commit separately.
