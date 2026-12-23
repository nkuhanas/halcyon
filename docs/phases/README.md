# Phase register

**Agent operations** · [Proposal](Agents/README.md) · [D57](../../deltas/HAL-DELTA-0036.md) · [Spike](Agents/spike.md) · [Prior art](Agents/sources.md). Owner decisions and review recorded. Built on this Mac: scopes and migration, halcyond, sessions, headless jobs, capacity, evidence, delegations and the Settings Operations page. Linux builds run on enrolled machines. Event triggers wait. [Central history](Agents/central-history.md) is proposed.

**Launcher** · [Proposal](Launcher/README.md) · [D56](../../deltas/HAL-DELTA-0035.md). Behavior decided. Implemented and deployed for owner review.

**Power, Clipboard and System** · [Controls, lifecycle and tests](Services/README.md) · [D52](../../deltas/HAL-DELTA-0031.md)

**Files and Yazi** · [Use, verify and maintain](Files/README.md) · [D49](../../deltas/HAL-DELTA-0028.md) · [Startup and memory](../performance/files/README.md)

**Media** · [View, play, draw, redact and trim](Media/README.md) · [Editor](../../deltas/2026-12-23T01-30-00Z-media-editor.md) · [Viewer](../../deltas/2026-12-23T03-00-00Z-media-viewer.md)

**Shared UI and Capture** · [Controls, local log and qualification](SuiteUI/README.md) · [HAL-ADR-0002](../decisions/HAL-ADR-0002.md) · [Measured costs](../performance/ui-capture/README.md). D38–D40 add on-demand media capture, redacted activity, transient alerts and the common Swift presentation layer.

**Shared suite** · [Local profile](../../profiles/README.md) · [D36 signing and maintenance](../../deltas/HAL-DELTA-0015.md) · [D37 reusable apps and appearance](../../deltas/HAL-DELTA-0016.md). Use the same runtime and independent fixtures for each profile.

**Native login WM** · [Controls and recovery](WindowManager/README.md) · [Measurements](../performance/wm/cutover/README.md). [D32](../../deltas/HAL-DELTA-0011.md) extends the D31 trials to native login and [D35](../../deltas/HAL-DELTA-0014.md) retires the predecessor. Resume safe work within Halcyon. The owner relaunches after a crash. [D33](../../deltas/HAL-DELTA-0012.md) covers personal WM signing across updates.

**Current bar** · [Independent login bar](IndependentBar/README.md) · [Release measurements](../performance/README.md). D28–D30 cover startup, local RAM controls and selectable themes. D32 retires SketchyBar recovery. The [native bar handoff](Bar/README.md) and [five-meter trial](Meters/README.md) are historical. Their code was removed. Their instructions apply only to the linked revisions.

**Separate review** · [Native shadow desktop](Shadow/README.md). The manual reader is opt-in. Agent work stays synthetic. Promotion and new live effects remain pending.

**Offline baseline** · [Integrated offline desktop](Offline/README.md) · [Qualification](Offline/qualification.md) · [Performance](Offline/performance.md). [D25](../../deltas/HAL-DELTA-0004.md) records R1 disposition and supersedes the earlier stop point. [R1 corrective review](R1-review/README.md) · [R1a–R1d scope](R1/01-phase-specification.md). The owner accepted [P0 discovery](../discovery/README.md) as a basis at `97f47e4eea46ea464454a1b06d1cbeb2267f2162`. [D01–D22](G0.T/disposition.md) govern scope. The owner [accepted D23](R1/01-phase-specification.md) against `867219ae02eb2870ac1f65c76fb5cb45ab0dad0c`. The [G0.T package](G0.T/README.md) records the prior proposal.

[D24](../../deltas/HAL-DELTA-0003.md) selects native Swift window management at S4 and supersedes the derivative alternatives. The [new qualification](R1-review/qualification.md) and [suite roadmap](R1-review/README.md#proposed-sequence) accompany the correction to the [R1 executable](R1/03-implementation-report.md). R1 is limited to explicit local passive observation. The [earlier review](R1/06-gate-decision.md) remains historical. [R1-D01](R1/04-delta-register.md) requires passive reads and accepts incomplete membership. Review the [qualification matrix](R1/05-verification-evidence.md) and [performance misses](R1/performance.md) separately from scope. No automatic deployment is authorized.

## Historical sequence

The progression below preserves the earlier proposal. It has been superseded by the [G0.T roadmap](G0.T/roadmap.md) and [R1 review amendments](R1-review/README.md). P0.0 covers specifications and offline checks. Live stabilization is recorded in the [AeroSpace runbook](../runbooks/aerospace.md). Each package keeps its review decision separate from technical evidence.

| Gate | Package | Status | Prior gate |
| --- | --- | --- | --- |
| G0.0 | [P0.0 — Desktop baseline and contracts](P0.0/01-phase-specification.md) | Draft | None |
| G0.1 | [P0.1 — Read-only desktop observer](P0.1/01-phase-specification.md) | Planned | G0.0 |
| G0.2 | [P0.2 — Native workspace rail](P0.2/01-phase-specification.md) | Planned | G0.1 |
| G0.3 | [P0.3 — Actions and application policy](P0.3/01-phase-specification.md) | Planned | G0.2 |
| G0.4 | [P0.4 — Layout planner in shadow mode](P0.4/01-phase-specification.md) | Planned | G0.3 |
| G0.5 | [P0.5 — Window backend decision and trial](P0.5/01-phase-specification.md) | Planned | G0.4 |
| G0.6 | [P0.6 — Daily-driver qualification](P0.6/01-phase-specification.md) | Planned | G0.5 |

The earlier option to retain AeroSpace as the mature endpoint is superseded. D24 closes fork, vendoring and derivative work. Halcyon will own S4 policy, layout, membership and execution. D31 records the first timed trial. D32 authorizes the native WM as the default.
