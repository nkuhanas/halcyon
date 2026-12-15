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
4. **Recover and give fresh work.** Choose **Workspace → Allocate**. With panels closed, type a few letters or click **Input +1**. Choose **Inspect → Partial layout**, then type again. Three sibling holds survive even with zero reservations. Choose **Revoke → Recover → Allocate → Inspect → Arrange**. Confirm a new verified edit, the old unknown outcome and zero holds. This is the same broker and isolated sink exercised in the headless checks. The separate-process run is a test program, never a listener in the app.
5. **Optional, owner only.** Choose **Shadow → Read my windows** to start the local reader. Check the **READ ONLY** label. Click the display count for topology, age, missing data and gaps. Open a window's information button for process birth, lifetime, evidence source, geometry, visibility, attention and eligibility. **Providers** shows the eleven sources. Pick two eligible windows and repeat the split. With insufficient evidence, review the reason and use **Try a fixture** instead. No grant or second screen is required to explore the fixture.

A violet slot is an assumption. A ring means occupancy is unknown. The preview never infers workspace membership from observed position, a title or a rail count. Checking up to eight windows defines the entire temporary planning set. The read-only and fixture views use separate inventories. Switching source or returning to Simulator discards the draft. No proposal is a verified placement.

## Verify without opening a window

```sh
tools/verify-shadow.sh
```

Use a full Git history including `4f8672ff214d04c7cd28e7c3c494ec5120d72dad` for the pinned reproducer. For the optional P0 schema checks set `HALCYON_HISTORY_PY` to an existing Python interpreter with `jsonschema`, or use the prepared `.venv/bin/python`. The verifier runs the existing `tools/verify-offline.sh` first. It neither launches an app window nor invokes the local reader. The original, independently buildable synthetic app remains available via `tools/preview.sh`.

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
