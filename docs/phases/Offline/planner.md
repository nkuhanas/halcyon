# R7 · Swift window planner

[Offline desktop](README.md) · [Owner direction](../../../deltas/HAL-DELTA-0003.md) · [R7 acceptance cases](../R1-review/native-wm.md) · [Performance](performance.md)

`WindowPlanner` depends only on `DesktopCore`. It accepts a value for prior state, a versioned observation, a typed intent and a policy. Its [entry point](../../../packages/planner/Planner.swift) yields a proposed next state and ordered changes, a refusal, or a request for missing evidence. Even a successful proposal has no way to focus an app, move a pointer, query a provider or read a clock. `halcyon-plan-fixtures` builds independently of the R1 test executable.

## Reproduce the oracle

```sh
tools/build.sh debug halcyon-plan-fixtures
tools/build.sh release halcyon-plan-fixtures
.build/release/halcyon-plan-fixtures tests/fixtures/planner
.build/release/halcyon-plan-fixtures tests/fixtures/planner 7 --trace
python3 -B tests/verify_planner.py .build/{debug,release}/halcyon-plan-fixtures
```

[Recorded calls](../../discovery/evidence/splits.json) and the [probe's fake geometry](../../discovery/probes/splits.py) establish the inputs. The [translated cases](../../../tests/fixtures/planner/p0.json) and [independently authored expected values](../../../tests/fixtures/planner/expected.json) are plain JSON. [Python](../../../tests/verify_planner.py) checks the translation against the archive, compares exact results, audits symbols and compares the canonical bytes of five shuffled seeds in separate processes per build. The historical script is never run.

In this table H splits a width and V splits a height. The low-coordinate child comes first. Rectangles are `[x,y,width,height]` in backing pixels at zero gap. In rows with three leaves the first leaf, 10, stays at `[-600,0,600,960]`. The last column gives the remaining two rectangles. Window 20 is the anchor and 30 is the arrival.

| P0 case | Result | Leaf order | Rectangles of the split |
| --- | --- | --- | --- |
| wide-left | H left | 30,20 | [0,0,600,600] [600,0,600,600] |
| wide-midpoint | H right | 20,30 | [0,0,600,600] [600,0,600,600] |
| square-left | H left | 30,20 | [0,0,400,800] [400,0,400,800] |
| square-midpoint | H right | 20,30 | [0,0,400,800] [400,0,400,800] |
| tall-above | V up | 30,20 | [0,0,600,480] [0,480,600,480] |
| tall-midpoint | V down | 20,30 | [0,0,600,480] [0,480,600,480] |
| prior-focus | V up | 10,30,20 | [0,0,600,480] [0,480,600,480] |
| new-focus | V up | 10,30,20 | [0,0,600,480] [0,480,600,480] |
| explicit-anchor | H left | 10,30,20 | [0,0,600,960] [600,0,600,960] |
| stale-anchor | V up | 10,30,20 | [0,0,600,480] [0,480,600,480] |
| failed-join | joinDenied | 10,20 | Unchanged, no edits or attention |
| failed-join-without-focus | joinDenied | 10,20 | Unchanged, no edits or attention |

All ten placements match. The old explicit-20 path bypassed saved geometry and reconstructed 1200 × 960. Missing 999 fell back to saved 600 × 960. With identical authoritative bounds the two hints produce the same up split. The [split checks](../../../tests/planner/Splits.swift) cover both paths and focus before and after insertion. Both historical failures exited 7 without layout or swap. One still requested focus and the other requested none. R7 deliberately removes the incidental request. Neither the archive nor this comparison demonstrates a WindowServer effect.

### Three traces

```text
prior-focus     H1/2(10,20) → H1/2(10,V1/2(30,20))    2 edits
before          10=[-600,0,600,960]  20=[0,0,600,960]
after           10=[-600,0,600,960]  30=[0,0,600,480]  20=[0,480,600,480]

failed-join     H1/2(10,20) → H1/2(10,20)             0 edits
before / after  10=[-600,0,600,960]  20=[0,0,600,960]

primary lost    owner.9=1  owner.14=2                  no activation
before          1=[0,0,1600,1000] visible    2=[-1920,100,1920,1080] visible
after           1=[-1920,100,1920,1080] hidden   2=[-1920,100,1920,1080] visible
```

## What a commit preserves

- **Evidence.** The [contract](../../../packages/planner/Contract.swift) binds session, source epoch and consecutive sequence, logical tick, runtime and topology revisions, intent generation, policy and identity. [Fences](../../../tests/planner/Evidence.swift) require matching visibility, complete exact members, versions and verified geometry on every affected tree. Partial counts and missing fields ask for evidence. Contradictions and reused or ambiguous instances fail closed. Application checks the entire prior state and input cut again. An arrival must be a separate eligible lifetime. Membership aliases and simultaneous PID births must agree.
- **Geometry.** [Indexed binary trees](../../../packages/planner/Tree.swift) use iterative traversals. Only a selected leaf splits. A required anchor must exist in the destination. Optional hints can fall back through two-entry history, eligible focus, pointer containment, nearest center and stable leaf order. A sampled pointer must belong to the attachment and satisfy the logical age bound. Explicit direction wins. Otherwise width ≥ height chooses H. Midpoint ties choose the high side. No usable pointer defaults right and records why. A missing rectangle requests evidence.
- **Local edits.** [Integer geometry](../../../packages/planner/Geometry.swift) subtracts the gap once, floors the first rational share and assigns the rest to the second child. Subtree minima can clamp a cut. Infeasible edits produce no plan. Retain manual ratios and a resolved feasible cut while its span holds. Resize visits the affected subtree. Directional search walks to the nearest eligible ancestor and descends along the facing edge, preferring overlap, center distance and stable order. A move exchanges two eligible leaves. A boundary or infeasible exchange refuses. There is no cross-display wrap, global pointer centering or attempt to imitate vendor reparenting.
- **Membership and presentation.** Removal promotes the sibling. A no-follow send joins both homes into one edit for the same lifetime. Floats retain a restore point and unclipped origin, size and scale. Reattach to a surviving sibling or record a new anchor. Fullscreen uses the usable workspace, solo its inset. Both mask siblings without destroying the underlying tree. Edits update that tree once while hidden. Closing or transferring the target releases the mask. Restoring never replays obsolete window identities. This is workspace presentation only.
- **Topology.** [Bindings](../../../packages/planner/LayoutState.swift) preserve owner slots 1–10 and 11–20 as two policy arrays. Internal and allocation spaces are independent. Prefer the built-in or main display for the laptop role. Ambiguous assignments require evidence. On one display, conserve the surviving owner's visible slot and remember both banks. An agent attachment cannot be the built-in or main display. Losing it suspends its tree, removes its projection and requires a fresh allocation even when the display number returns. Empty topology waits for evidence.
- **Attention.** A selection is logical. Same-slot navigation advances its generation. A first tile can become the local selection without fabricating a focus history. [Application replay](../../../tests/offline/Workflows.swift) independently verifies delayed placement after navigation, anchor loss and superseded presentation. No injected keyboard, pointer, foreground or capture request follows a successful plan.

[Topology](../../../tests/planner/Topology.swift), [operations](../../../tests/planner/Operations.swift), [adversarial cases](../../../tests/planner/Adversarial.swift) and [properties](../../../tests/planner/Properties.swift) exercise both loss orders, recycled IDs, negative origins, mixed scales, odd extents, repeated docking, disappearing siblings, masked arrivals, transfers, immutable failures, 1,024 generated transitions and depth 1,000. The integrated [bridge](../../../packages/offline/Bridge.swift) compares the exact set of changed instances with the simulator's independent diff. [R8](simulator.md) owns evidence of the simulated outcome.
