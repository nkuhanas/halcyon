# Native shadow desktop · candidate for review

## Try it in one window

From a full checkout of `review/native-shadow-desktop` on Apple Silicon, macOS 26, Apple Swift 6.3.3, macOS 26.5 SDK, run

```sh
tools/shadow.sh
```

This builds and runs `halcyon-shadow --window`. The ordinary resizable AppKit window opens in **Simulator**. It has no authority over another window. Skip the optional local inventory step to keep everything synthetic. Close the window or press ⌘Q to discard the session.

1. **See a proposed split.** Choose **Shadow → Try a fixture**. Check **Editor** and **Terminal**, in that order. Leave slot 9 selected and click **Split right**. Read the current and proposed frames, then open **Details** to see the assumed order and tree. Only checked windows participate.
2. **See a refusal.** With the first window selected in the frame table, choose **Move → Left**. There is no neighbor there. The previous tree remains visible and the request is marked withheld. Try the amber **Notes** row and open its information button to inspect an ambiguous match. Reset the fixture, repeat the split on slot 14 and inspect the negative origin on the second display.
3. **Work through revocation.** Switch to **Simulator → Revocation → Play**. The agent has issued work by turn 15 and queued work at 22. At 26 the grant ends. The widget disappears, the issued edit stays unknown and the queued edit is cancelled. Watch the primary editor continue. Use **Success** for the control with verified edits. Both standard replays supply 120 scripted attempts. Unscripted typing counts separately from elapsed turns.
4. **Take control of the timing.** Choose **Workspace → Allocate → Inspect → Delay layout**. With panels closed, type a few letters or click **Input +1**. Reopen **Inspect**. The issued layout waits for readback. Choose **Revoke → Recover → Allocate → Inspect → Edit model**. Open **Inspect** to check the new revision and verified receipt. Open **All receipts** to find the old unknown outcome. You can also choose **Finish layout** or **Cancel layout** during a delay. Try **Partial layout** for an interrupted sibling edit. Three holds survive even with zero reservations. The real process run uses a separate test program with the same broker and isolated sink. The app has no listener.
5. **Optional, owner only.** Choose **Shadow → Read my windows** to start the local reader. Check the **READ ONLY** label. Click the display count for topology, age, missing data and gaps. Open a window's information button for process birth, lifetime, evidence source, geometry, visibility, attention and eligibility. **Providers** shows the eleven sources. Pick two eligible windows and repeat the split. With insufficient evidence, review the reason and use **Try a fixture** instead. No grant or second screen is required to explore the fixture.

**Eligible only** hides windows that lack the evidence for a proposal. **Show all** brings back every refusal. Neither command changes the checked set. After the first split, choose a row in the frame table, check another candidate and split again to join it next to that anchor. If every checked window already has a place, **Rebuild right** starts a new tree for the set and resets ratios. End solo or return floating windows to tiles before rebuilding.

A violet slot is an assumption. A ring means occupancy is unknown. The preview never infers workspace membership from observed position, a title or a rail count. Checking up to eight windows defines the entire temporary planning set. The read-only and fixture views use separate inventories. Switching source or returning to Simulator discards the draft. No proposal is a verified placement.

## Review the two paths

[Coverage and corrections](qualification.md) · [Reader, planner and broker boundaries](boundaries.md) · [Measurements](performance.md) · [Applications and vendor exits](workflows.md)

These images are private renders of synthetic data from the AppKit presentation code. They contain no real display, window, application or user activity.

[![Two overlapping windows on the left and the equal split proposed for a hypothetical workspace on the right](evidence/renders/shadow-split.png)](evidence/split.txt)

In the [split trace](evidence/split.txt), the two proposed frames are each 747 × 888 points with a six-point gap. Moving the first leaf left would cross the boundary. [The refusal](evidence/renders/shadow-refusal.png) preserves both frames. Compare the [annotated plan](evidence/renders/shadow-plan.png), [changed neighbors](evidence/renders/shadow-neighbors.png), [second bank](evidence/renders/shadow-secondary.png) and [compact view](evidence/renders/shadow-compact.png). Inspect [source selection](evidence/renders/shadow-source.png), [identity](evidence/renders/shadow-evidence.png), [display generations](evidence/renders/shadow-displays.png) and [provider coverage](evidence/renders/shadow-providers.png).

[![Owner still editing on the primary display while the agent has three synthetic windows and a scoped widget on the second display](evidence/renders/agent-new-work.png)](evidence/delegation.txt)

[Issued work](evidence/renders/agent-pending.png) can outlive its permission to dispatch. A separate [partial edit](evidence/renders/agent-holds.png) illustrates why all three siblings require evidence. Compare [the revoked scope](evidence/renders/agent-fenced.png), [verified replacement layout](evidence/renders/agent-new-work.png) and [new model receipt](evidence/renders/agent-scope.png). The [four-process trace](evidence/delegation.txt) checks the same rules at the transport boundary.

Compare [the active grant at turn 23](evidence/scenes/agent.png), [revocation at 26](evidence/scenes/revoked.png) and [the success control at 120](evidence/scenes/success.png) against the [five replay traces](evidence/desktop.jsonl). In the application workflow, [the reveal at turn 7](evidence/scenes/workflow.png) and [the detached terminal at 26](evidence/scenes/terminal.png) both show four editor deliveries. Advancing time does not create input.

## Verify without opening a window

```sh
tools/verify-shadow.sh
```

Use Git history including `4f8672ff214d04c7cd28e7c3c494ec5120d72dad` for the pinned reproducer. For the optional P0 schema checks set `HALCYON_HISTORY_PY` to an existing Python interpreter with `jsonschema`, or use the prepared `.venv/bin/python`. The verifier runs the existing `tools/verify-offline.sh` first. It neither launches an app window nor invokes the local reader. The original, independently buildable synthetic app remains available via `tools/preview.sh`.

The main command checks correctness, archive integrity and accounting. To evaluate measured limits separately, run `python3 -B docs/phases/Shadow/verify.py --require-targets`. Expect exit 2 for one 1,000-window topology p95 miss. All ten additional trials passed. The two older R1 strict checks also remain open. See [coverage](qualification.md) and [measurements](performance.md) for the complete results.

For short text demonstrations after verification, run

```sh
.build/release/halcyon-shadow-check trace
.build/release/halcyon-delegation-ipc-check trace
```

## Manual checks still due

These are owner-initiated checks. Use the existing displays, settings and permissions. Do not type secrets, change permissions, unplug a display or use a real vendor workflow.

| Check | Expected result |
| --- | --- |
| Launch and navigate | One normal window. Tab and Shift-Tab traverse controls, Return activates, Escape dismisses. ⌘K opens the simulator palette. Space plays or pauses and Right steps. Ordinary editor letters count deliveries without recording text. |
| Release across revocation | During Revocation, press and hold a scoped control before turn 26. Release after the widget disappears. The old command cannot run, even after a new allocation. Repeat across a scenario reset. |
| Resize | Shrink to the minimum and enlarge, try both slot banks and a narrow panel. Verify readable frames, stable highlights, unobscured rail and alignment of buttons and hit areas. Repeatedly resize the proposed split and compare both diagrams. |
| Visibility | Minimize with ⌘M and restore. Cover the window fully and uncover it. Check playback suspension. With a local inventory open, the source must stop on full occlusion and require **Restart**. Old controls must have no effect. |
| Opt-in inventory | Open the local reader once. Compare two existing windows against known positions without moving them. Check unavailable AX, unresponsive applications or absent displays only when already present. A source gap must invalidate a proposal. Switch to Simulator and verify no real readings appear there. |
| Timing and exit | Use the application menu's **Print Timing Summary**, then close or quit. Terminal receives only aggregate times and counts. Confirm the process exits, no observer persists and the desktop remains usable. |

The summary retains up to 512 durations per stage, including event timestamp to receipt, receipt to commit, draw wait, drawing and backing-layer submission. Coalescing and abandoned draws are counted. Physical input start, compositor completion, visible latency and native-cadence misses remain unmeasured. No screenshot, key contents or window titles belong in a review report.

## Recommendation for this review

**Evaluate the rehearsal with existing permissions. Hold production promotion and live actions.** The smallest useful check is to inspect two already-open windows in the local reader, compare the stated frames and identities with the visible desk, and try the proposed split. Do not move either window. If the evidence is insufficient, record the reason category and compare with the fixture. Keep titles, paths and screen content local.

This review grants no new observer privilege or execution authority. AeroSpace stays the sole writer. A [single disposable Yazi reveal](workflows.md) would be a separate decision after independent readback is available. [Vendor exit criteria](workflows.md#what-still-supplies-the-real-desktop) identify the other evidence needed before a transition.
