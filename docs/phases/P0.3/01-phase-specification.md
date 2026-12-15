# P0.3 · Actions and application policy

Route selected desktop actions through one command path per action.

**Planned** · Prior gate G0.2 · Review pending

## Scope

Begin with a reversible launch action. Plan separate handoffs for profile routing, capture, session and power actions. Retain physical remapping and per-device mouse behavior. Leave forced termination out of the initial transfer.

## Qualification

Exercise repeated key presses, profile reuse, canceled saves, focus changes during launch, stale PID reuse and Moonlight exit. Confirm no duplicate actions and no unapproved permission changes.

## Recovery

Disable the transferred action before restoring its prior binding. Release any temporary assertions and verify normal typing.

## Decision for review

Decide the first action and the limits of close escalation and privileged controls.

## Phase package

- [Contract bundle](02-contract-bundle.md)
- [Implementation report](03-implementation-report.md)
- [Delta register](04-delta-register.md)
- [Verification evidence](05-verification-evidence.md)
- [Gate decision](06-gate-decision.md)
