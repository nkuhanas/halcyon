# Phase register

**Current milestone** is [owner review of P0 discovery](../discovery/README.md). The [proposed roadmap](../discovery/P0-07-roadmap.md) adds agent interfaces, sovereignty, session and system integration to the earlier scope. The original draft gates below remain unapproved. Reconcile scope and ordering after the owner review.

The progression below is proposed. P0.0 covers specifications and offline checks. Live stabilization is recorded in the [AeroSpace runbook](../runbooks/aerospace.md). Each package keeps its review decision separate from technical evidence.

| Gate | Package | Status | Prior gate |
| --- | --- | --- | --- |
| G0.0 | [P0.0 — Desktop baseline and contracts](P0.0/01-phase-specification.md) | Draft | None |
| G0.1 | [P0.1 — Read-only desktop observer](P0.1/01-phase-specification.md) | Planned | G0.0 |
| G0.2 | [P0.2 — Native workspace rail](P0.2/01-phase-specification.md) | Planned | G0.1 |
| G0.3 | [P0.3 — Actions and application policy](P0.3/01-phase-specification.md) | Planned | G0.2 |
| G0.4 | [P0.4 — Layout planner in shadow mode](P0.4/01-phase-specification.md) | Planned | G0.3 |
| G0.5 | [P0.5 — Window backend decision and trial](P0.5/01-phase-specification.md) | Planned | G0.4 |
| G0.6 | [P0.6 — Daily-driver qualification](P0.6/01-phase-specification.md) | Planned | G0.5 |

A backend replacement is optional. A decision to keep AeroSpace at G0.5 can proceed to qualification with that backend.
