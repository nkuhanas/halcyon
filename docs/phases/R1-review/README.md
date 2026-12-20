# R1 corrective review and native desktop direction

[Owner decision D24](../../../deltas/HAL-DELTA-0003.md) · [Corrective evidence](qualification.md) · [R7 planning](native-wm.md) · [R8 execution](executor.md) · [Suite map](suite.md) · [R2 delegation](delegation.md)

**Owner disposition pending.** The owner reviewed `4d6c1a679602f33092754dc827a69ad20b6e5b0b`. The checkout and upstream main both matched that base. The corrective Swift implementation and regression tests are at [8349b00](https://github.com/nkuhanas/halcyon/commit/8349b00c293617a713d9d0620fdb57671f66d586). Review the complete package including the measurements. From a checkout, `git log -1 --diff-filter=A --format=%H -- docs/phases/R1-review/README.md` identifies its introducing revision. Record the owner's decision against the full submitted revision. A verifier cannot confer acceptance.

## Recommendation

**Accept R1 for explicit, local, passive observation.** The three review failures were reproducible and are covered by passing corrective tests. The owner can read the cache and cancel work while a failed provider is being reaped. Loss of evidence is visible. The runs found no unaccounted accepted work, provider leak, unauthorized command or false recovery of the lost report. These are the [R1 correctness criteria](../R1/01-phase-specification.md) relevant to this pass.

**Keep performance qualification open.** Both strict numerical checks exit 2. The proposed decision leaves every existing target in force. It authorizes no unattended service, deployment, live qualification, new permission or effect. In particular, the screen-order correction is source-backed and tested only with synthetic displays. Actual output mapping and current full-provider cost remain open. Preserve the earlier outage evidence. Do not treat a favorable cached percentile as evidence that a backend or desktop is responsive.

Before relying on continuous observation, locate the fresh-connection tail without weakening peer validation, retest bounded reuse under mixed demand, eliminate expensive redundant reads and account for all clients. Compare owner waits through the worst interruptions and the idle cost of the full active suite. Recheck the native screen mapping and release overhead separately on an authorized reference configuration. Any recurrence of stale evidence masquerading as new, hidden mutation, wrong attribution of a target, lost reservation or leaked provider reopens the correctness gate.

**Next decision.** Review R7a as the first native WM implementation. Authorize only the fixture boundary, two banks, split plans and topology transition if that scope is acceptable. R2 has a separate synthetic test proposal. Neither is included in accepting R1.

## What changed

All three findings reproduced in isolation on the reviewed production sources. The corrections retain the passive [R1-D01 contract](../R1/04-delta-register.md) and the [Swift toolchain and R1 scope](../R1/01-phase-specification.md).

| Boundary | Corrected behavior |
| --- | --- |
| Evidence | An invalidated occupancy report followed by missing inventory loses its count and aliases. Workspace 9 goes from `~2` to `?`. A candidate alone cannot restore a count. Health, journal, text and structured answers agree. `completeMembership` stays false |
| Responsiveness | Detach a timed-out worker on the owner, clean up on a dedicated serial lane and fence replacements until reap. During retirement cached reads, cancellation and shutdown remain serviceable. A final shutdown join retains the login lock after closing clients |
| Standalone read | Consume an invalidation and its matching receipt on the original deadline. Return `unavailable / invalidated` with no torn view. Retain strict batch and frame checks. No alternate command or implicit retry |
| Display attribution | Interpret the rail's one-based position against checked screen order. Previously, two valid display numbers could be assigned to the wrong banks. Reject inconsistent samples. Even a matching file remains indirect evidence |

Run the [isolated checks](qualification.md#reproduction) before considering any live work. The [previous R1 archive](../R1/evidence/manifest.json) belongs to its original product revision. Do not transfer a previous live result to the changed reader. Nothing here installs a service, authorizes effects, changes a key, delegates a display, or replaces the current desktop.

## Proposed sequence

D24 settles **who builds the WM**. Halcyon owns native Swift policy, membership, layout and execution. AeroSpace is the current independent writer, behavioral reference, passive bridge and rollback option. Keep the [historical roadmap](../G0.T/roadmap.md) and its qualification requirements except where the owner has superseded them. Phase numbers identify deliverables. They need not dictate implementation order.

| Review point | Deliverable and proof | Boundary |
| --- | --- | --- |
| **First native code after review · R7a** | Pure Swift fixture runner and deterministic planner. Both ten-slot banks, one or two synthetic screens, local split, refused insertion and display loss. Reconstruct [all twelve P0 cases](native-wm.md#p0-fixture-oracle), compare independent expectations and repeat with shuffled storage | No AeroSpace runtime, native calls or shell. A partial R1 snapshot cannot seed an authoritative layout |
| R7b–c | [Tree, overlay and timing tests](native-wm.md#proposed-r7-acceptance). Stable fractions, direction, send, float, reversible solo and late launches across topology or intent changes | Produce plans only. Discarding the planner must leave the desktop untouched |
| R2 · independent after R1 review | [Delegation trace](delegation.md#worked-interleaving). Owner typing on primary, scoped agent on secondary, grant expires or is revoked mid-work. Show exact receipts, zero stale sends, no replay across scopes and unchanged owner state under pressure | Synthetic execution only. A display grants no keyboard, pointer, clipboard or global attention rights |
| R2S / R2R | Restore project, attempt, agent and presentation context independently of tmux execution. Qualify framed transport, scoped authentication and replay offline first | Actual SSH, remote operation and MCP remain separately gated. No listener |
| R3 / R4 | After R2, separately authorize one [Yazi reveal](suite.md#files-terminals-and-retirement) to an exact tab, then qualify app launch and placement independently of attention | Keep the existing opener and launcher until each operation verifies its target, result and rollback |
| R5 / R6 | After R1, share telemetry and workspace evidence. Render fixtures, then authorize separate rail, widget, HUD and palette tests. Gate controls on R2 | Keep SketchyBar until its [data and policy dependencies](suite.md#sketchybar-is-a-data-dependency) are replaced. A new renderer cannot create missing facts |
| R8 | After R2, R4, R7 and native profiling, qualify the [native adapter, atomic ledger and rescue](executor.md) for a disposable login | One writer per domain. Quiesce legacy hooks and publications before enabling execution. Prove rollback with Halcyon unavailable |
| R8G | Only after scoped authority, native presentation and an eligible executor, test an isolated secondary display with the [graphical gates](../R1/graphics.md) | A display does not create a second input seat. Capture, input and topology trials each require explicit authority |
| R9 / R10 | Transfer input, pointer, apps, files, capture, power, network and lifecycle one domain at a time. Unify release validation, provenance, installation and rollback | Preserve specialized engines. Retire Firefox PWA routes progressively with profile preservation. Require independent rescue and [daily operation qualification](../G0.T/roadmap.md#retirements-and-qualification-discipline) |

Keep S4 ownership within one monorepo. Use Swift 6.3.3, SwiftPM, strict concurrency, one sequential owner and supervised adapters. The same registry and scoped evidence should serve humans and agents. Process boundaries follow blocking, recovery or privilege requirements. Preserve existing physical chords, Yazi-first workflows and independent access throughout. No R2 or R7 target, executor or authority is included in this change.
