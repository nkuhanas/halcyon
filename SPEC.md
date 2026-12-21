# HAL-SPEC-0001 · Halcyon

**Revision 0.2.2 · Product direction accepted · Technology selection pending · R1 on hold**

[Owner dispositions](docs/phases/G0.T/disposition.md) · [Proposed stack](docs/decisions/HAL-ADR-0001.md) · [Qualification](docs/phases/G0.T/05-verification-evidence.md) · [Roadmap](docs/phases/G0.T/roadmap.md) · [Original 0.1.0](SPEC-0.1.0.md)

## 1. Objective

Halcyon is a personal macOS desktop environment and machine control plane. An owner using physical keys and an authorized agent using structured operations deserve the same capabilities, state quality and outcome verification. The owner retains final authority. Optimize together for coverage, sovereignty, agent operability and concurrent work. Bound latency, memory, CPU, wakeups, energy, capture costs and contention as the system grows.

A representative interaction starts when the owner opens a terminal and immediately switches workspaces. The terminal should land in its intended split without taking attention back. Meanwhile an agent on a different display should be able to inspect its app and render a result without taking the owner's keyboard, clipboard or pointer. If macOS cannot deliver that isolation for a given action, report the limit before attempting it. The owner can inspect, suspend or revoke the allocation.

## 2. Authority and scope

The owner accepted [P0 discovery](docs/discovery/README.md) at `97f47e4eea46ea464454a1b06d1cbeb2267f2162` as the basis for continued engineering. The [disposition](docs/phases/G0.T/disposition.md) supersedes conflicting recommendations. Acceptance of evidence confers no permission to deploy. Explicit owner decisions, accepted deltas, this master direction, the active phase and its accepted contracts govern in that order. Proposals and fixtures supply examples until approved. Surface material conflicts for review.

| Status | Scope |
| --- | --- |
| Accepted direction | Sections 1–8 and D01–D22 describe the product, responsibilities and permission boundaries. Specific mechanisms, thresholds, test coverage and pacing remain reviewable. |
| Authorized today | G0.T research, documentation, temporary benchmarks, isolated tests and read-only local observation. Existing dotfiles and vendors remain authoritative. |
| Proposed for approval | D23 and [HAL-ADR-0001](docs/decisions/HAL-ADR-0001.md) select Swift 6.3.3, a single reducer owner, native adapters and presentation, a shared local session and one release workflow. |
| After affirmative G0.T disposition | Build the read-only [R1 observation slice](docs/phases/G0.T/roadmap.md). Preserve independent desktop operation. This approval would cover neither activation at login nor consequential control. |
| Separate decisions | Live mutation, permission changes, installation, network access to control, display creation or takeover, service registration, handler changes, backend handoff, vendor retirement and disruptive testing. No weakening of platform protections. |

The [historical gates](docs/phases/README.md), glossary and P0.0 schemas retain their original status. The old observer, rail and backend sequence is historical. No compatibility promise attaches to an example identifier, transport or package layout.

## 3. Architecture

One monorepo and release manage the product. Use a single writer per mutation domain and a shared provider per observed source. Choose process boundaries where a stall, privilege, resource or failure must be contained. Keep blocking OS, file, provider and agent calls outside the sequential state transition and UI paths.

- Address **durable logical resources** such as the owner's workspace slots, projects and policy separately from **instances** such as processes, windows, connections, display attachments, UI elements, captures and tmux panes. An opaque reference carries scope and generation. Reuse of an OS identifier, loss of continuity or conflicting identity invalidates it.
- Distinguish desired state, pending operation, observed fact and inference. Attach provenance, completeness, epoch, request sequence, observation time, freshness limit and last-good revision to provider data. Admit partial deltas only against a compatible base. Publish bounded snapshots, scoped incremental changes and explicit gaps. Coalesce refresh demands.
- Each action describes typed arguments and results, grants, OS prerequisites, resource preconditions, side effects, cancellation, timeout, retry rules and verification. Admission checks identity, current intent, availability, budgets and conflicts. Recheck before dispatch and again before accepting evidence. A receipt relates request, principal, targets, planned and actual effects, evidence and terminal status. An accepted request can still fail, be superseded or finish with an unknown effect. Reconcile before repeating uncertain work.
- Keyboard routes, native surfaces, CLI, local IPC, remote clients and MCP use one registry. Discovery explains unavailable operations. Semantic app adapters and Accessibility come before visual inspection and coordinate input. Neither observed content nor an instruction supplied by an application can confer authority.
- Keep the base model independent of vendor semantics, focus transport and how clients connect. See the [P0 control study](docs/discovery/P0-04-control.md) and [architecture supplement](docs/phases/G0.T/architecture.md).

## 4. Behavioral requirements

The [behavioral inventory](docs/discovery/P0-01-behavior.md) supplies the reference and evidence of divergences. Preserve intentional contracts. Repair races, stale targets, silent errors and unsafe broad effects. HAL-01 through HAL-07 continue their original intent. The [gate trace](docs/phases/G0.T/02-contract-bundle.md) distinguishes exercised examples from qualification still owed.

| ID | Invariant |
| --- | --- |
| HAL-01 | Observation paths cannot acquire a production writer. Exactly one active authority may dispatch each class of mutation. |
| HAL-02 | Failure cannot prove absence. Reject old, conflicting and generation-mismatched state. Bound queues, reconcile gaps and mark stale or unavailable data. |
| HAL-03 | Keep two or three owner banks of up to ten, display assignment and fallback, occupancy, visibility and actual focus distinct. Dynamic workspaces and agent rails extend beyond those twenty slots. |
| HAL-04 | Preserve physical positions, device normalization, modifier precedence, native editing and app exceptions including Ghostty, CLion and Moonlight. Explicit navigation, even a repeated choice, supersedes deferred attention. |
| HAL-05 | Preserve pointer-directed local insertion, stable unrelated branches, directional movement, focus history, local fullscreen, floats, pointer policies and identity-safe solo restoration. Enforce minimum-size and topology fallback. |
| HAL-06 | Launch, placement, activation, close, quit, park and restore each require a fresh target and appropriate authority. Placement grants no attention. Leave unrelated apps, windows and documents alone. |
| HAL-07 | Keep evidence on the owner's own machines and bounded. Failure, recovery and rollback must work without the failing component. |
| HAL-08 | Give people and agents the same resource semantics, discoverable actions, verification and structured failure explanations. Keep observed state separate from permissions and desired effects. |
| HAL-09 | Make Yazi the routine file manager. Resolve exact session, tab, working directory and selection. Preserve Finder, protected panels, normal browsers and necessary compatibility paths. No implicit PWA data deletion. |
| HAL-10 | Allocate display, workspace, owned instances, logical focus, global attention, capture and compute independently. Revoke conflicting foreground work on human input. Preserve unrelated background work. |
| HAL-11 | Support scoped remote agents, bounded delivery, cancellation, session recovery, task context, attention routing and terminal presentation independent of remote execution. |
| HAL-12 | Own native per-display presentation. Widgets bind to shared projections and registered actions. Budget, suspend, attribute and remove temporary surfaces. |
| HAL-13 | Control applications, input, files, displays, audio, power, hardware telemetry, network, shell, capture, sessions, lifecycle, automation and appearance wherever feasible. Explain system and vendor limits. |
| HAL-14 | Bound per-client, per-operation and total cost. Exercise low idle, interactive tails under load, memory retention, recovery, scale and meaningful contention before promotion. |
| HAL-15 | Validate configuration and provenance. Ship one qualified version set, support reversible handoffs and preserve an independent way to recover a usable desktop. |

## 5. Authority, concurrency and remote work

Trust is configured by the owner. A principal can receive an expiring, task-scoped profile with routine control of allocated resources. Do not prompt per permitted operation. Authentication, grant, resource ownership, macOS permission, admission, foreground lease and successful effect are independent. Credential use, privilege, destructive effects, external communication and observation of sensitive content require separate policy. Revoke promptly, invalidate queued work and audit attributable outcomes.

A secondary or virtual display is presentation capacity. Treat global activation, menu state, pointer, keyboard and clipboard as shared unless a qualified mechanism proves otherwise. Keep logical cursors and views independent. Pause on lock, console change, session ownership conflict, disconnection or display loss as appropriate to the effect. Prefer app-specific operations without activation. Expose an honest unavailable result or use a separately authorized isolated session for workloads that require independent input. See [graphical computing](docs/phases/G0.T/graphics.md).

Remote operation is a product requirement. The initial design uses scoped clients over authenticated SSH and Tailscale, without a new public listener. Represent project, task, agent, host, session, pane, terminal, allocation, pending decision and evidence separately. tmux preserves running work. Halcyon restores presentation and context only when identity and authority still match. A hidden terminal may consume no rendering budget. Distinguish direct observation, agent assertion, heuristic and unknown. See [remote authority and session orchestration](docs/phases/G0.T/remote.md).

## 6. Ownership and native presentation

Long-term ownership matters even where a vendor performs well. The [sovereignty matrix](docs/phases/G0.T/sovereignty.md) separates present ownership, transition, mature direction and qualification. Target S4 for state, policy, actions, orchestration, layout, integration, native shell and recovery. Target S3–S4 for window execution. AeroSpace remains transitional. Investigate OmniWM and Rift mechanisms against licenses and qualification requirements. Preserve mature specialized engines where valuable. Keep macOS protections intact, isolate private capabilities and maintain a fallback when they disappear.

A shared, demand-driven model supplies per-display rails, panels, telemetry, HUDs, command palettes, temporary context and interactive widgets. Prefer bounded native declarative composition. Attribute each dynamic surface to an owner, allocation, scope and lifetime. Stop work when invisible. No independent widget polling or default arbitrary scripting. The shell must remain restartable and replaceable independently of observation and emergency recovery.

## 7. Performance, evidence and privacy

Maintain regression fixtures for deterministic state and geometry, resource inventories, burst and stall behavior, transport and rendering. Qualify the actual M5 with 16 GiB first. Repeat the same tiers on the planned M5 Max with 64 GiB before raising limits. Label synthetic resources explicitly. Report distributions, failures, high-water marks, measured costs, uncertainty and instrumentation bias. [Performance evidence](docs/phases/G0.T/performance.md) and [proposed budgets](docs/phases/G0.T/budgets.md) have different status. Visible frame delivery, true idle energy and production reliability require live qualification.

Diagnostics retain the smallest useful explanation. Make retention configurable and bounded. Preserve no credentials, private images, raw terminal contents, window titles or activity histories in the repository or default traces. Keep attribution and payload access distinct. Capture only by grant and need, confine to a verified target, cap bandwidth and lifetime, and revoke access on loss of authority.

## 8. Delivery, recovery and change control

Each transition requires pinned inputs, schema validation, a measured preflight, shadow or isolated trial, a named sole writer, bounded failure behavior and a tested fallback. Stop and verify the prior writer before granting its successor. Revoke the successor before restoring the old owner, start a new observation epoch and reconcile. Retain last-known-good policy, original user data, independent keyboard and terminal recovery paths and a way to disable failed components without them running.

The [roadmap](docs/phases/G0.T/roadmap.md) defines the next evidence needed. Resolve routine implementation details within accepted contracts. Return material changes to product semantics, architecture, authority, permissions, licensing, production ownership or maintenance obligations for owner review against a named revision.
