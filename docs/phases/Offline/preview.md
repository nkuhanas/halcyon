# R5/R6 · Interactive offline desktop

[Offline authorization](../../../deltas/HAL-DELTA-0004.md) · [Suite contracts](../R1-review/suite.md) · [Rail fit evidence](../../discovery/shell.md) · [Physical bindings](../../discovery/evidence/reference.md)

## Try the preview

Run `tools/preview.sh` from this checkout to open a single ordinary macOS window. Everything drawn inside the two simulated displays comes from fixture data. Quitting the preview discards the session. It has no global keyboard listener, permission prompt or installation step.

1. In **Workspace**, choose slot 4 on the laptop rail. Select **New**, then **Split → Right**. Click either window to select it. Try **Resize**, **Float**, **Full** and **Solo**. **Split** also offers directional focus and movement.
2. Use **Send** to move the selected window to 17. Select 17 in the other bank to find it. **Close** removes the selected simulated window. **Detach display** folds both banks onto the laptop. The bank control at the right of the toolbar switches banks. Reattach with **Attach display**.
3. Return to workspace 9 on the laptop. Choose **Allocate**, then **Inspect** in the Agent section. Try **Arrange** or **Request focus**. Click the resulting activity row to inspect its outcome. **Revoke** releases the grant. The owner's view of the allocated screen supports inspection without transferring keyboard authority.
4. Use the scenario menu and choose **Revocation**. The initial frame is paused. **Play** advances one logical tick per 100 ms. Step past the refused request at tick 12, the private widget and the outstanding work at tick 25. At tick 26 the grant ends. Check **All receipts** for the difference between cancellation and an uncertain issued effect. Continue to see display loss and reconnection.
5. Compare **Success**, **App workflows** and **Recovery**. Replay restarts playback. Reset returns to the paused scenario seed. In Yazi the hover row and checkmark for the existing selection have distinct meanings. The tmux status in the footer tracks the task separately from the terminal window.

**Keyboard inside this preview.** Space toggles playback. Right arrow steps. Tab and Shift-Tab select controls, Return invokes and Escape dismisses. Use **Commands** or ⌘K to filter actions by name or ID. Try `workspace.4`. The **Simulated chords** tab shows each emission with its rule position, destination and transport. Try `Option+1`. Use arrows, scrolling or page buttons to browse. Amber explanations identify unavailable routes. No actual F-key is sent.

## What the shell shows

| Surface | Data and behavior |
| --- | --- |
| Rail | 34 preview points high. The top inset is reserved once in simulated display coordinates. The renderer maps the remaining backing pixels below the rail. Left and right groups reserve a scaled notch exclusion. Every visible owner bank retains all ten stable targets before optional readings are fitted |
| Status | Blue fill means focused, green outline means visible elsewhere, solid dot means occupied, no marker means known empty, hollow dot means unknown, amber dash means stale. Click the telemetry group for all eleven modules, units, source explanations and freshness |
| Tree | Display attachment generation, workspace, tree structure and up to eight visible frame readouts in display-local pixels. The canvas scales each axis to fit the preview area. Use readouts for exact geometry |
| Widgets and HUD | A private text widget binds to the active lease. The HUD is a passive drawing with no hit target. A popover takes its own input while visible. Click an activity row for the recorded explanation |
| Applications | Window geometry and placement come from the integrated session. The editor advances one character per simulated input while it holds the logical selection. The text and terminal output are illustrative. Yazi uses the simulated directory, loaded entries, hover and selection. No command or application depicted inside a tile runs on the machine |

The [surface](https://github.com/nkuhanas/halcyon/blob/4f8672ff214d04c7cd28e7c3c494ec5120d72dad/apps/preview/Surface.swift) builds a hit map in the same pass as the pixels. Press and release must still agree on the control, selected owner resource, display generations and grant. The [controller](https://github.com/nkuhanas/halcyon/blob/4f8672ff214d04c7cd28e7c3c494ec5120d72dad/apps/preview/Preview.swift) retains only transient UI state alongside the shared session. It discards private text cache entries and outstanding presses across lease changes, replay and reset. Panel transitions invalidate the old buttons before another event can act on them. Shaped text is capped at 1,024 cached runs. [Providers](../../../packages/offline/Providers.swift) sample on the session's logical clock. Drawing a second rail or opening an inspector never starts a collector. The [AppKit view](https://github.com/nkuhanas/halcyon/blob/4f8672ff214d04c7cd28e7c3c494ec5120d72dad/apps/preview/Window.swift) uses Core Animation backing. Playback uses one timer while visible, with a separate one-shot HUD expiry. Minimize or fully cover the window to suspend playback. A paused, settled session has no recurring rendering timer.

## Provider and routing limits

The session updates only subscribed modules. Workspace coverage follows ledger revisions, gaps and recovery. CPU and memory sample at most every 2 simulated seconds, GPU every 3, disk, link and sleep every 5, volume every 10, tunnel every 15, clock and battery every 30. Changes in device facts or controls invalidate the affected readings sooner. These are injected deadlines, with no background thread per module. A paused session remains still until an action occurs.

In **Recovery**, open telemetry at tick 45. The fixed display output rejects speaker changes. Presses held over an output change are discarded even if the label stays the same. The battery is low, the clock switches to UTC, storage loses freshness and a reported VPN has no physical link. At 60 the fixture has no installed battery and cannot establish tunnel status. At 75 speakers return and the tunnel starts. At 90 normal readings return. The awake policy only asserts its simulated hold on external power. Controls cannot open settings, set a device level, select a network or create a real power assertion.

The [registry](../../../packages/offline/Registry.swift) maps all 83 pinned F13–F20 emissions to 56 actions. Four rule positions are explicitly unavailable. Rules 73–74 require a Firefox profile route and 75–76 require an Obsidian adapter. The [original first-match risks](../../discovery/evidence/reference.md#first-match-risks) remain separate. Rules 177 before 179 and 180 affect Print, and 525 before 533 affects Fn+H. No assumption about live precedence, modifier transitions, pointer centering, Moonlight input ownership or application exemptions is needed to simulate an already translated emission.

## Headless checks

`tools/verify-offline.sh` runs the integrated offline checks. For direct shell work from a release build use these individual modes.

```sh
.build/release/halcyon-preview --verify
.build/release/halcyon-preview --render .build/preview
.build/release/halcyon-preview --benchmark
.build/release/halcyon-preview --paced 60
.build/release/halcyon-preview --idle 60
.build/release/halcyon-preview --retention
```

Only `--window` enters AppKit's application loop. The other modes use a [software bitmap](../../../apps/preview/Headless.swift) with the same Core Graphics, Core Text, layout and input code. `--verify` compares repeated raster bytes and hit targets, exercises minimum-size and 2× layouts, checks notch exclusions, clicks through window and authority actions, navigates the palette and tests release of a held control across revocation. Simulated occlusion must stop the clock, invalidate the hit map and leave an empty canvas untouched. `--render` writes only synthesized PNGs. All 1,200 ticks across five scenarios at both tested sizes also compare incremental output with a complete repaint, byte for byte and control for control. The [gallery](README.md#rendered-examples) includes concurrent work and its tree inspector at tick 23, revocation at 26, detach at 40, a new attachment at 54, unknown GPU telemetry at 60 and the recovery gap at 30. No display capture is used.

[Frame measurements](../../../apps/preview/Measurements.swift) use a 1,296 × 784 point canvas. Each workload has 48 warmups and 1,000 timed samples. Full frames include hit map generation and synchronous software drawing. The combined workload also includes scenario advancement and projection. The two-rail case repaints just the rail surfaces. Two more cases measure a resize click from hit lookup through verified editing and full repaint, with and without a held agent request. Paced playback repaints changed regions on steady turns, with a complete repaint for structural changes. It uses the same 10 Hz logical cadence with a warmup of one complete scenario and counts missed 100 ms deadlines. Idle measurements hold a warmed 2× bitmap and a paused session after 100 cycles of revocation, display loss, reconnect, gap, recovery and reset. The retention run takes a checkpoint every 100 cycles through 1,000. The interval includes the deliberate final wake. See the [cohort and limitations](performance.md). Task counters exclude WindowServer, physical presentation, energy at the wall and other processes.

Actual menu dispatch, window placement, occlusion callbacks, real input and visible frame deadlines remain unqualified. These require separately scoped checks. The simulated display controls cannot create, move or disconnect an OS display.
