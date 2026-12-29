# Halcyon WM at login

[D35](../../../deltas/HAL-DELTA-0014.md) makes Halcyon the only window manager after migration. The bar and manager have separate login items. Click the clock to check the workspace connection. **WM unavailable** means the bar lacks a current, authenticated page. Check the installed processes before requesting a repair.

```sh
cd ~/projects/halcyon
tools/wm.sh status
tools/wm.sh login-status
tools/bar.sh status
```

Look for **Halcyon WM · active**, **Login selection · native** and **Workspace source · Halcyon WM**. WM shortcuts arrive from Halcyon Input. `tools/apps.sh status` reports **keys + WM ready** when they are connected. Each active display should have one fresh bank. A selected login item alone cannot prove that a writer is running.

## Everyday use

These examples use the original profile.

- Physical Command plus a digit selects 1–10. Caps/Option plus a digit selects 11–20. Zero selects 10 or 20. The built-in display takes the first bank when available. On one display the rail shows the selected ten-slot bank and switches pages on a cross-bank chord. The 83 historical emissions resolve to the same 56 actions. [Halcyon Input](../../../profiles/README.md#keyboard) delivers them directly to the native owner queue on the enrolled desktop.
- On an empty workspace the only visible surfaces should be your wallpaper and bar. A clear, borderless one-point key receiver behind the rail prevents typing into a parked application. It has no label, buttons, mouse handling, logging or key forwarding. Caps+Return opens Ghostty. Caps+E opens Yazi. A process-specific grace interval covers activation before the new window appears.
- On a wide tile, put the pointer in its left or right half. On a tall tile choose the top or bottom half. Caps+Return splits that leaf. Ties choose right or down. When the pointer is elsewhere, as in a send to another display, the new window takes the right half of a wide tile or the bottom half of a tall one. Close reflows surviving siblings. Hover follows real movement without cursor warping. Solo and local fullscreen preserve the workspace.
- Move a window left, right, up or down. It leaves its place, which closes, and splits the tile it moves toward: the longer side, level with where it was. So **right** then **up** ends at the top right. Two halves of one split trade places and keep their ratio. A tile too small to split trades places too. With nothing on that side, the split it shares turns: of two stacked windows, **right** gives it the right half and the other window the left half.
- Try 1 → 10 → 1 → 10 quickly. The last number should win even when a previous app finishes activating late. The bar accepts verified state for the current selection. During rapid input, superseded slots need not flash on the bar.
- The display controls belong to the real 34-point bar. There is no separate overlay or resident countdown. The [local link](../../../integrations/bar-session/NativeRail.swift) checks both peers and the private writer lock. A selection must carry the current session and revision, a rising sequence and age below 200 ms. A page expires at four seconds. A stale page cannot dispatch a compatibility command while native ownership is armed.

### Cursor and close focus

In the original profile, select a workspace on the other monitor to carry the cursor to the same relative point. The whole display is the reference rectangle, including the strip occupied by the rail. A held button, physical movement, stale sample, display change or stream cancels the transfer. The optional [profile switch](../../../profiles/README.md) is `cursorFollowsWorkspace`.

A repeated key still supersedes older work. With confirmed visibility and the same selection and revision, the [state owner](../../../apps/wm-session/Transactions.swift) can finish without a layout, focus request or outline reset. The cursor can still cross if the selected workspace is on the other display. A partial rejoin or a local command routed from Moonlight needs a real selection. See [D42](../../../deltas/HAL-DELTA-0021.md).

After closing a tile with `focusFollowsPointer`, keep the pointer still. The managed window that expands under it should receive focus. [Post-close selection](../../../apps/wm-session/CloseFocus.swift) uses the verified frames from the completed reflow and a new topmost hit. A transient hit on the old layout cannot authorize a raise. Stop on new intent, a press, changed identity or an unconfirmed target. See [D44](../../../deltas/HAL-DELTA-0023.md) and [measurements](../../performance/navigation/README.md).

### Moonlight

Open a managed stream on an empty workspace: the selected one, or else the one shown on the display where Moonlight opened. Focus on a stream then selects its workspace, as for any window. The sole focused video window should fill its display below the rail. An explicit float rule opts out. A shared slot, ambiguous window, changed foreground or resize refusal can prevent fitting. The stream stays on its own workspace when you switch away.

On first launch, the [stream adapter](../../../apps/wm-session/Stream.swift) can bind a sole visible video window to the empty selected slot before title-bar focus arrives. It verifies the same handle, foreground process, activation, intent and two consistent observations. The fit still requires actual focus. A new owner command cancels the pending match. A launch the WM started holds the stream back only until the launched app quits or six seconds pass. Moonlight connects in one window and plays the video in another. When the first is hidden, the video takes over its workspace. [Launch regressions](../../../tests/wm/Stream.swift) cover both banks.

If the stream is not tiled or outlined, `tools/wm.sh status` names what it last waited on: `launch`, `occupied`, `unmatched` or `unfocused`. The `stream` list in the trace keeps the time of each change. `unfocused` means that the stream has a workspace but Moonlight does not report the focus on its window.

Physical **Command+Q** in the managed stream switches keyboard ownership through Halcyon Input. With **LOCAL CONTROL** showing, every WM chord works and acts on the stream window like any other: send it to an empty workspace, float it or close it. A stream keeps a workspace to itself, so sending it to an occupied one is refused. Keys that no rule claims pass to Moonlight, by the owner's private map. The focused stream gets the focus outline in either mode. Hovering another tile does not take focus from the stream; click it or select a workspace. Selecting a different slot should park the stream on its display. Refocusing the stream does not change keyboard ownership. The WM does not enable remote keyboard capture, simulate a key or terminate the session.

If the indicator appears but navigation fails, check `tools/apps.sh keyboard status` for the authenticated WM link and `tools/apps.sh status` for the active desktop. A native login item without an active shortcut receiver cannot handle a local selection. After the next sample, inspect `login.latest.navigation.fromStream` in `tools/wm.sh status --json`. This counts workspace requests received with the stream in front, including rail clicks. It cannot identify a physical chord. `login.latest.recovery.streamTiles` counts fits, and `streamConstrained` counts independently observed floating fallbacks. Missing optional counters mean no such event in this worker. `login.latest.launches.stream` names what a stream without a workspace last waited on: an open `launch`, an `occupied` workspace or an `unmatched` window. `login.latest.desk.shown` lists the workspace each display shows. See [D45](../../../deltas/HAL-DELTA-0024.md).

## Focus outline

**Click the clock → Focus outline.** The default is on. [Both palettes](../SuiteUI/README.md#focus-outline) use a two-point rounded gradient inside the window. The outline does not resize the tile or float. It can cover two points of content. The fixed 12-point outer radius approximates rounded corners. App-specific corner shapes and visible presentation timing remain unqualified.

- The [native observer](../../../apps/wm-session/Reconciliation.swift) joins the local foreground app and focused AX handle to the selected managed lifetime and its on-screen, normal-level WindowServer row. The latest selected slot or pointer location alone cannot qualify a window. Require the same activation, layout and foreground at delivery. Ignore superseded observations and samples at least 250 ms old. A window must fit the work area. The existing outer-edge exception handles up to two excess points on the right or bottom if no other display is involved.
- [Four disjoint strips](../../../packages/ui/FocusOutline.swift) draw one path. The [WM surfaces](../../../apps/wm-session/OutlineSurfaces.swift) have no key, focus or drag role. [Mouse events pass through](https://developer.apple.com/documentation/appkit/nswindow/ignoresmouseevents). The hover hit test also skips a decoration encountered by window number. A menu or a different window still obstructs it.
- Check the visible stack before choosing a [window level](https://developer.apple.com/documentation/appkit/nswindow/level-swift.property). Use level 1 above a clear tile and level 2 above a clear, participating float. A click can then bring the app forward without hiding the mark. When another window at the target or strip level overlaps the target, use [relative ordering](https://developer.apple.com/documentation/appkit/nswindow/order%28_%3Arelativeto%3A%29) directly above the target at its own level to preserve occlusion. A new obstruction can briefly precede readback. Schedule a 35 ms follow-up through the existing single observation loop. The time to visible presentation may vary. The all-windows inventory includes hidden windows. Its order is unsuitable here. Rejoin the target against an [at-or-above query](../../../apps/wm-session/ServerCut.swift). Require the same owner, level and bounds for each strip in the correct group. Check independently using Apple's [visible front-to-back order](https://developer.apple.com/documentation/coregraphics/cgwindowlistoption/optiononscreenonly).
- [Presentation state](../../../apps/wm-session/FocusOutline.swift) allows one corrective submission after an unconfirmed submission, then hides on repeated mismatch. A stable held target stays hidden. Fresh focus or a new scene can qualify again. No AX write, focus request, permissions prompt, new process or additional repeating timer. Missing evidence expires at 1.25 s on the existing tick. The normal idle observation is due after 650 ms. A confirmed unchanged target requires no resubmission.
- A held button allows inspection and restacking of the same outline only. It cannot adopt a different focus. Drag hints request at most one additional observation every 64 ms. A text selection keeps the same frame. A changed frame while pressed withdraws the outline until release. The WM clears decoration on workspace transitions, suspension and loss of eligibility. An ordinary solo window is eligible. WM fullscreen, a parked, invisible or uncertain window, an empty slot and an unconfirmed identity are ineligible. The Capture picker and display filter exclude the WM process. Check exported pixels only in an owner-initiated capture.

`tools/wm.sh status` and `tools/wm.sh status --json` expose `login.latest.outline` on the existing roughly 15-second sample. `disabled` means the switch is off. `idle` means nothing was shown at that sample. `submitted` awaits readback, `verified` means the four frames and order matched and `withheld` means the order could not be confirmed after a retry. Submissions, confirmations and holds count transitions in this worker. None counts owner commands, screenshots or app frame writes.

**Checks.** Run `tools/verify-wm.sh` and `tools/verify-ui.sh` offline. The separate [cost and ordering checks](../../performance/outline/README.md) use detached AppKit drawing and a pair of isolated processes. With the installed WM, focus two tiles in turn, hold the button inside a focused tile for three seconds, select text, move across banks, try a floating window above a tile, drag it, then visit an empty slot. Only the focused eligible window should have the border and edge clicks should reach it. Check both palettes, switch off and back on, and check fresh workspace pages on both displays. End with the original palette. No app launches or content recording are required.

## Floating windows

Press **Caps+V** or **Option+V** on a window. Move and resize it normally. Clicking the exposed part of a tile should let you type in that tile while the float remains above it. Switch away and back to check its workspace and last on-screen frame. Sending a float to another workspace keeps its latest position and size on that display. A send across displays translates the offset from the work area in points and clamps it to fit the receiving display. Toggle again to put it back into the layout. Solo and local fullscreen can temporarily hide it.

**Halcyon Settings** reads the installed float rule before showing its first window. Click the clock to open it over a tile. Hover and click between the two. The float should stay visible and both should accept focus. When you explicitly retile Settings, it returns to normal stacking. The same rule applies to future suite apps that opt into [WorkspaceWindow](../../../packages/ui/WorkspaceWindow.swift). See [D48 and the real order checks](../../../deltas/HAL-DELTA-0027.md).

**Other applications** retain native control of their own levels. [D34](../../../deltas/HAL-DELTA-0013.md) defines the intended order relative to managed tiles. Halcyon checks the current focus, exact window lifetimes, front-to-back order and workspace membership. It ignores streams, dialogs, masked surfaces and unrelated workspaces.

macOS doesn't raise one app's window above another app's, and it raises any window it activates. With a float on the workspace, the WM therefore uses [two private calls](../../../apps/wm-session/QuietFocus.swift) under the [owner's approval](../../../deltas/2026-12-21T08-10-00Z-floats-above-tiles.md):

- **Hover and keyboard focus** give a tile the keyboard and leave it below the float. If the focus doesn't read back, the tile is raised as usual. Three misses in a row end the quiet path for that window.
- **A click, or an app that raises itself,** still covers the float. The [repair](../../../apps/wm-session/FloatingOrder.swift) waits until 0.3 seconds after the last click or key. It makes the float's app active, raises the float and hands the keyboard back, then reads back the order and the focus. A failed repair isn't repeated until you press a WM key or the focus changes. An app that raises itself again without new input gets three repairs.

Without the calls, tiles are raised as before. `tools/wm.sh status` counts repairs, and tiles kept in place or raised.

### Utility windows on two displays

A click can change focus. It cannot send an identified window to the workspace on the other screen. For a float sent to a hidden workspace, keep its preferred on-screen frame separate from its parked observation. Park on the source screen without resizing when possible. Translate and fit the preferred frame when revealing it on the destination. If an interrupted move left just one column showing, rejoining can repair the preferred bounds in memory. Only a later placement request may move the window.

Some toolbars stop at the screen edge with a taller strip than a simple title bar. [Corner verification](../../../packages/wm/Coordinates.swift) allows up to 72 points vertically, at most one point across, on exactly one display. The observed and requested corners must match. A second column, overlap with the other display or a misplaced strip fails verification.

[Regression](../../../tests/wm/UtilityPanel.swift) covers sending a float from the upper screen to slot 3, clicking, navigating the other bank, leaving and returning five times, then reconnecting a worker while parked. It also covers a previously saved one-column position. The slot, display arrangement and window sizes are test inputs. One-time moves do not create application rules.

## Installation and upgrade

Use the signed [application workflow](../../../deltas/HAL-DELTA-0015.md) as the logged-in owner. Save work, release the mouse buttons and use a local application before switching builds. Shortcuts can pause for a few seconds. A native update does not start a previous manager.

```sh
tools/apps.sh status
tools/apps.sh profile check
tools/verify-wm.sh          # offline
tools/apps.sh update wm     # explicitly build, sign, check, replace and confirm
tools/apps.sh status
```

For an initial deployment only, select the private profile, prepare the login bar and WM, check the installed WM's Accessibility grant with `tools/wm.sh login-check` and explicitly authorize enrollment before enabling either. Halcyon WM does not detect, import from or stop another window manager. Quit any other window manager first.

### Keeping Accessibility across updates

[D33](../../../deltas/HAL-DELTA-0012.md) covers this per-user identity. An ad hoc signature changes with the executable. The [macOS designated requirement](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements) for that build can contain just its code hash. To opt in to a repeatable personal identity, provision exactly one self-signed, non-CA code-signing certificate named **Halcyon WM Local Development** with its private key in the current user's login Keychain. Use Keychain Access Certificate Assistant or managed local provisioning. Restrict the key to signing, protect it from export and limit automatic private key use to Apple's code signer. The key must remain private. A process with access to this signing key could impersonate this local app. This is a personal build, unsuitable for distribution.

For a first signed installation, `tools/wm.sh prepare --local-signing` pins the public certificate. A missing, duplicated or changed identity blocks replacement. Use `tools/apps.sh enroll` once for an existing signed WM and an installed bar. Use `tools/apps.sh signing-check` to test two temporary copies without replacing either app. Neither command creates a private key, resets Accessibility or changes system trust.

During signing, macOS can ask for access to the private key. Check that the requester is Apple's `codesign` using the intended local key. [Keychain access choices](https://support.apple.com/guide/keychain-access/kyca1243/mac) apply to that key. Keep passwords in the system dialog. The installer waits up to five minutes with the old bundle in place. If signing exits or times out, cancel any leftover prompt before retrying. Only authorize an active signing request for this key. It never needs a password on its command line. Key permission and app Accessibility are independent.

The owner grants Accessibility to **Halcyon WM.app** under System Settings → Privacy & Security → Accessibility. Keep the current grant across updates signed by the pinned certificate. An identity change, such as the initial transition from an ad hoc build to the certificate, can require a fresh entry. Only in that case remove the old **Halcyon WM** row with **−**, choose **+**, press **⌘⇧G**, enter `~/Applications/Halcyon WM.app` and enable the newly added row. Return to an ordinary local application and repeat `tools/wm.sh login-check`. Toggling the old row can leave the old signature in place. A successful check from Terminal alone does not verify the launch item. Never edit the permissions database. An ordinary update keeps the grant when the designated requirement still matches.

The LaunchAgent runs once per Aqua login without KeepAlive. A fresh login starts with empty banks and discovers eligible arrivals. Applications and startup integrations follow the selected profile. A private login-local [checkpoint](../../../apps/wm-session/NativeLedger.swift) retains hints for an interrupted session. Halcyon checks process birth, alias, window geometry and fresh AX/WindowServer matches. It reads the complete matched set twice before publishing. Unmatched or retired windows are left alone. The checkpoint cannot replay a command.

If the public join is ambiguous for multiple checkpointed windows with exactly the same process birth and parked frame, [D43](../../../deltas/HAL-DELTA-0022.md) authorizes the optional private number lookup during reattachment only. Require two complete, identical bindings. If the lookup fails, leave those windows alone. This restart rule gives no discovery or focus authority. See [D50](../../../deltas/HAL-DELTA-0029.md) for the separate, time-limited new-window check.

For a signed refresh, return to a local app and release modifiers and mouse buttons. The installer checks the active session before unloading it. A transient change during the switch can leave the new guardian waiting for safe re-entry. A same-login native rejoin with a valid checkpoint can restore workspace controls under Moonlight. A cold start still waits for local focus. Check the active writer and fresh banks after the update.

## Connecting a monitor

A topology change fences the writer, closes its Input listener and invalidates the rail. The guardian waits for that process to exit. The replacement controller takes a fresh AppKit and Quartz snapshot and validates it before accepting Input actions and before publishing the rail. The guardian has no AppKit event loop, so its earlier screen list cannot veto a reconnect. An unsettled topology backs off from 250 ms to 8 s. No pending command passes into a different lease.

The built-in display gets the first bank. The other display gets the second. Folding the pair keeps the surviving display's visible slot. The ledger remembers both choices while folded. On reconnect, the new display identities use those bank choices, even when the system recycles numbers. Earlier checkpoints can supply only the recorded visible choices. A fresh layout request uses current frames. Rejoining alone never sends stored frames or requests focus, with one exception: [a move that was cut off](README.md#when-a-move-is-cut-off).

If the bars do not settle, check `tools/apps.sh status` and `tools/wm.sh status`. A locked desktop, secure entry, a held mouse button, remote ownership or a mirrored or unsupported topology can defer re-entry. During a physical check, dock and undock in a local app, confirm one fresh bank per display, then navigate each bank. Check that the visible slots survive, activation stays local and only the new session accepts input. These checks are separate from [the headless worker tests](../../../tests/wm/Recovery.swift).

### When a move is cut off

A window can open, close or refuse its size in the middle of a workspace switch. If the WM can't prove where its windows ended up, it stops that worker and starts a new one. Until 2026-12-20, two things made this look like a crash:
- **Slow restart.** A held modifier, mouse button or password entry refused the restart, and each refusal doubled the wait, up to 8 seconds. A held modifier no longer matters on a restart. The other two are retried as they end, and don't lengthen the wait. A cold start still waits for released modifiers.
- **A half-placed desktop.** The new worker joined the windows as they were, and passive checks refused that desk until the owner pressed a workspace key. Now the new worker selects the current workspace again, once, from fresh reads. It does this only if the last worker stopped halfway through its own move, in a local app, and at most once in 30 seconds. It doesn't move the pointer.

`status` shows the interruption and the last command before it. Activity records `heldInput` and `secureEntry` apart from `unsafeSession`.

### When a window is slow to return

The previous writer saved only the windows it matched immediately. A partial read during a display change could erase the assignments of parked windows. A second successful enumeration then had no saved homes to check. Hiding or minimizing a window just before a restart could produce the same loss.

[The login checkpoint](../../../apps/wm-session/NativeLedger.swift) now saves confirmed homes and unresolved assignments together. The optional V1 fields keep older files readable. The shared limit is 96. A pending entry reserves its window number, keeps its last preferred frame and remembers the original display bounds if it was parked there. It does not count toward rail occupancy. Ordinary arrival and stream discovery cannot claim it on the currently selected workspace.

[Retries](../../../apps/wm-session/HomeRetries.swift) use the existing census. A stable row can get one public Accessibility probe per turn, with backoff up to eight seconds. The initial pass has an 850 ms budget and each late attempt has a 120 ms budget. These are cooperative deadlines between reads. A native call already in progress can overrun one. The same worker requires the original retained element for a hidden window. Across a restart, check process birth, window number, prior placement evidence and a unique public match. The [restart-only ambiguity exception](../../../deltas/HAL-DELTA-0022.md) does not authorize breaking a tied match in the background.

A failed split can shrink a surviving tile just before the newcomer disappears. Given the owner's later private API authorization, [displaced-sibling recovery](../../../apps/wm-session/Reattachment.swift) can corroborate a **unique public join** during startup or a deferred retry. It needs the original process birth, alias and saved home plus two equal current frames, the same AX handle and two independent exact AX window-number reads. The proof is temporary. Missing evidence keeps the reservation. Rejoining alone requests no frame or attention change. The next eligible navigation, even to the currently visible slot, can restore the layout.

Two complete, equal readings must agree before [a late match rejoins its workspace](../../../packages/wm/OwnerDesk.swift). A newer user command cancels the attempt. Rejoining cannot move or activate an app. If the window is parked on the selected workspace, select the number again to reveal it. A positive identity conflict discards the stale hint. A missing row needs 30 seconds of continuous absence and a separate successful empty query for that window number. A hidden row, a missing process read or time asleep does not establish closure.

Use `tools/wm.sh status` to see the number awaiting confirmation and the first reconnect's reasons. In JSON, `login.latest.unmatched` is the current pending count, `recovery.gaps` groups initial misses and `recovery.rejoined` counts later public matches. The local activity log records aggregate reasons and recoveries. It cannot reconstruct assignments erased by older builds. The [regression](../../../tests/wm/HomeRecovery.swift) exercises repeated partial reads, hidden floats, unplugged parking corners, supersession, full capacity and the real checkpoint writer without touching the desktop.

## What happens when you press another number

[OwnerInbox](../../../apps/wm-session/OwnerInbox.swift) keeps one latest destination and can retain one preceding window send. Pressing a workspace key right after sending a window cannot turn the send into a bare switch. A transfer belongs to the original focused window and activation, expires before dispatch at 700 ms and grants no later focus request. Only a sequence of navigation keys can follow it. Other edits cannot queue behind a pending send. An expired or refused transfer leaves the latest selection eligible. Suspended sessions discard pending work. The serial [placement lane](../../../apps/wm-session/Transactions.swift) checks the destination before and between window reads, before retry waits, before each move, after slow validation and before commit. A superseded response cannot publish the old selection or request late focus. Activation changes from a previous switch do not invalidate an absolute destination. Close and other target-specific commands still require the original focused lifetime and activation.

An AX message already in flight cannot be recalled. Check the latest destination before each resize and each position change. After a timed-out message, look for independent AX and WindowServer evidence of that attribute. A newer destination can preempt this wait. The final layout still requires a separate full-frame check.

If a switch still has an uncertain result, take two fresh matching observations for the same window lifetimes. Only continue if every change can be explained by the submitted work. Complete the remaining moves for the current destination or verify the previous workspace, reversing only Halcyon's own moves if necessary. Preserve original floating positions. Never repeat a disputed write. If an uncertain write or lost authority prevents continuing, retire the lease and start a fresh native session.

[Arrival settlement](../../../apps/wm-session/Transactions.swift) covers both independently identified new windows and verified launch matches. Some applications enforce a minimum size. Others cap their maximum size. After a disputed resize, require two stable observations and full containment in the intended visible, unmasked work area. A smaller frame must show an explicit size mismatch at the requested origin within one point and measure at least 120 by 80 points. When that frame can stay floating, restore only the siblings moved by the attempted split and verify every frame again. Never repeat the resize. The split counter excludes this outcome.

When an automatic placement still has an unknown effect, [hold just that arrival](../../../apps/wm-session/AdmissionHolds.swift). During an orderly worker exit, save its window number, process and process birth alongside the last committed homes in the private login checkpoint. A hold cannot establish a home. A replacement worker under the same guardian waits until the window has kept the same frame for two seconds, then makes one more automatic attempt. Some apps restore their own window just after opening, over the first placement, and then accept the same tile. If the second attempt fails too, it refuses any other for that lifetime, even after a focus change. Remove the hold on process replacement or two consecutive missing window observations. At capacity, withhold new automatic arrivals before dispatch. Ordinary navigation remains available. This protection requires a successful checkpoint and does not survive a new guardian. An abrupt kill before the checkpoint can lose the marker.

`tools/wm.sh status` reports a nonzero hold count, the app, what the WM asked for, where the window went instead and whether another try is due. The JSON equivalents are `login.latest.heldArrivals` and `login.latest.held`. No window titles go to the bar or the status report. Check `checkpointFailed` separately if that count appears after a failed placement.

When the existing leaf stays larger than its half, [the sibling check](../../../apps/wm-session/SiblingFit.swift) instead computes a new split at its observed edge. Require two identical fresh cuts, the original workspace and lifetimes, a matching incoming tile, a single shared boundary and unchanged unrelated frames. Move only that boundary. If the remainder falls below the window discovery floor, keep the new window floating at its verified position and restore its neighbor. The final proposal always needs another complete readback. No app name, minimum width or workspace number is a sizing rule. [Fixtures](../../../tests/wm/SiblingFit.swift) cover both orderings, both axes, negative origins, mixed scales, a folded bank, leaving and returning, closing the new window and seven unsafe readbacks.

A window that is already on a workspace can also stop filling its tile. A video app may lock its window to 16:9 once a picture arrives, for example. When it stays inside the tile it was asked to fill, at 120 by 80 points or more, [the commit step](../../../apps/wm-session/Transactions.swift) keeps it there as a tile at its own size. It does not float it or undo the owner's selection. This needs two identical fresh cuts, every other frame verified and nothing left to move, then one more complete readback. The next visits only move it. A new tile rectangle, or a new size from the app, makes the WM ask it to fill the tile again. A frame outside its tile is still a refusal. The size is kept in memory, so the first visit after a worker restart asks once more. `login.latest.recovery.keptTiles` counts these. [Fixture](../../../tests/wm/KeptShape.swift).

After an acknowledged partial navigation, only another absolute destination can continue. Membership changes and window closes require their own evidence. If retirement is unresolved before dispatch, a selection can wait for another observation. A newer number still replaces it. There is no background replay of a close, launch or uncertain write.

`tools/wm.sh status --json` reports aggregate counts under `login.latest.navigation`. `unchanged` counts settled repeats. `cursorMatched`, `cursorWithheld` and `cursorUnconfirmed` cover only candidate transfers. Received selections can coalesce before dispatch or be superseded in flight. Deferred counts waits, which can overlap terminal outcomes. Verified means frame commit, not presentation or a focus acknowledgement. The input time series covers successful layouts only. `login.latest.recovery` counts resumed layouts, switches that retained the prior workspace and size-constrained arrivals admitted as floats. `lastIssue` is the latest issue that entered recovery. A restored prior workspace counts as a withheld destination. Sampling does not retain key sequences or window identifiers.

### Windows opened outside the shortcuts

Open a new browser window, a private window or a Yazi window from Capture. Halcyon should discover an eligible new **window** even if another app keeps keyboard focus. An extra tab in the same native window stays in its existing tile. No application-specific rule is needed. Some apps, such as Steam, draw their windows from a helper that macOS lists as an accessory. Halcyon takes such a window when the helper belongs to a running regular app and the window is its main one.

[FreshWindows](../../../apps/wm-session/FreshWindows.swift) compares two earlier inventories, including hidden surfaces. A gap of two seconds or a change of generation resets the baseline. For a newly seen regular window it retains the initial selected workspace, optional anchor, process birth, identifier and topology for at most six seconds. Explicit profile routes and qualified utility placement take precedence. If the anchor disappears, the destination can still be used. A switch during discovery does not redirect the new window or request focus back. The first observation can lag the actual opening.

[Reconciliation](../../../apps/wm-session/Reconciliation.swift) checks Accessibility and WindowServer on the same lifetime. When public geometry cannot distinguish a new window, the [read-only number lookup](../../../apps/wm-session/Reattachment.swift) must agree across two enumerations. A missing symbol, an ambiguous match or a reused identity withholds that path. A later focus change can trigger another observation. Never infer creation from focus alone. No new keyboard receiver, click or synthetic input is involved.

Check `tools/wm.sh status --json` under `login.latest.launches.discovery`. Counts cover committed placements outside launch tickets. A background placement did not require that window to hold focus. Read misses, ambiguous reads and budget yields count probes, so one window can produce several. The optional time range covers the first usable WindowServer observation through verified placement for up to 2,048 samples per worker. It excludes time before the window appeared and does not measure presentation.

### Sending a tile to a hidden split

For a cross-display send to a hidden workspace, the window can park on its source display until you select the destination. If a shrink there would move it entirely off-screen, Halcyon first checks that the old frame at the destination will not touch a neighboring display. For an oversized crossing it reads the constrained position, shrinks the tile, then checks again. A confirmed offset at the system inset requires one final position change. A correctly aligned frame needs none. The full layout still has to pass the ordinary final check.

A repeat during a staged reveal can finish only an unsent step, after two matching observations on the same lifetimes and a fresh check at the writer. A newer destination can interrupt at each setter. Staging frames never become homes. If a worker has to reconnect, `login.lastWorkerFrameIssue` retains the last frame issue reported by that worker when its terminal failure matches the interruption. The issue may predate the failure. See [send and follow](../../../tests/wm/SendFollow.swift) and [constrained reveal](../../../tests/wm/ConstrainedReveal.swift).

Sending the only window on 13 to an occupied 12 changes its home immediately on a successful send. The second display stays on 13 until you select 12. Halcyon must still verify a split when that workspace first appears, even when the windows spent the entire send out of view.

A full-width window parked on the left can lose its last visible column if resized in place. Moving it straight to the right half at its old size can overlap another display. For ordinary windows that fit inside the receiving work area, [frame settlement](../../../apps/wm-session/FrameSettlement.swift) moves to an origin that fits both sizes, confirms that frame, resizes there, confirms the new size and moves to the final origin. This extra path runs only if moving directly before resizing would overhang the work area. A subsequent visit at the correct size needs no intermediate move. Every write still checks the current intent. The final layout requires a separate full read.

If another tile cannot settle, a sibling that reached its exact requested frame can return to the same parking edge at its verified new size. Never infer a successful switch from a partial split. The [regression](../../../tests/wm/ParkedSplit.swift) exercises both cancellation points, an ignored position, an ignored resize, a late reply and repeated switches. A worker that loses authority still retires. The optional `login.lastActiveInterruption` retains the cause separately from later startup checks such as a held modifier.

On re-entry the last saved selection can lag the desktop. [Visibility recovery](../../../apps/wm-session/NativeLedger.swift) can recognize one fully exposed, previously parked split from two matching observations. It requires the complete prior inventory, lifetime and bank agreement, no competing visible home on that display, and every tile at its intended origin. At most one tile can retain its prior size. This changes the observed page only. It preserves selection on the other bank, never issues a move or requests focus, and leaves any outstanding resize for a fresh owner action. `login.latest.recovery.observedSplit` records this distinction.

The empty-workspace key receiver may protect a parked application only after a matching live frame confirms it is still parked. An old hidden assignment alone cannot take keyboard focus away from a window the owner can see.

macOS can ignore the WM's request to come forward, which leaves the parked app with the keyboard. The WM checks after 80 ms and asks once more through Accessibility. The `receiver` list in the trace records which request worked, and `tools/wm.sh status` says when neither did. Launch chords do not depend on it: every app chord opens on the selected workspace unless another app comes forward after the key.

### Empty backdrops

An app can leave an empty, borderless window the size of the display, such as a backdrop from full screen. If it comes forward it hides every tile on that display. The WM moves it to the parking corner after two seconds. [EmptySheet](../../../apps/wm-session/WindowTrace.swift) accepts only a window with no content, controls or focus whose app has an ordinary managed window, reports content for that window, and has nothing filling a display. It gives up after three moves. `tools/wm.sh status` lists every other visible window that is on no workspace, with the reason.

### Closing and reopening a terminal

A stale offscreen WindowServer row can outlive an exited Ghostty process. Require independent observations before removing a window. For each lifetime, distinguish a confirmed exit, a visible contradiction and a window that is still alive but no longer visible. An invisible window with no confirmed exit leaves the active tree after two observations at least 90 ms apart. Keep its logical home, floating state and handle in the same bounded inventory. Returning requires the original process birth and AX element, a fresh generation and matching WindowServer evidence. It cannot inherit another application's home or focus. A continuously inconsistent **visible** handle still has a 650 ms safety deadline. [CloseWatch](../../../apps/wm-session/Continuity.swift) checks each requested close for up to 680 ms. A missing reply alone cannot retire a window. After that interval count the outcome as unconfirmed and let later observations establish removal. Never send a second press automatically.

Some apps, such as Spotify, hide a window when it closes and show the same one when they reopen. Once a retired window has left the screen, its return counts as [a new arrival](../../../apps/wm-session/FreshWindows.swift). It passes the ordinary discovery checks and opens where a new window would, not on its old workspace.

An app launch chord may wait in the single existing request slot while a window closes or the previous launch settles. Keep the original workspace and 700 ms deadline. A chord that arrives during an active workspace switch requires that exact destination to commit. Recheck local attention and the latest intent before dispatch. Navigation replaces a waiting launch. A close or launch already sent never goes back in this slot. An exited process, failed callback or expired match frees the launch slot without claiming placement.

Moonlight pauses departure evidence. Explicit local navigation can ask for another observation while streaming. A retirement requiring reflow waits for local control. The same unexamined loss cannot release and immediately requeue the request. Pending navigation expires at 1,200 ms.

When the last window closes, a waiting local launch still needs the observed empty page. Publish that page to the rail. Let the invisible key receiver protect it only while the slot, activation and deadline still agree. If another app takes focus, a late update cannot take it back. An outstanding workspace switch suppresses the old page. Every launch checks stream reservation at dispatch, including Caps+E and Caps+Return.

The login receipt counts launch commands received by the local handler, requests sent to macOS, process matches and placements separately. A busy queue, waits before dispatch, displacement and expiry during a wait have their own counters. A launch withheld by the executor records its last blocker, such as focus, destination or stream ownership. Repeated waits can belong to a single command. These totals cannot prove physical keyboard delivery. They contain no app names, input text, file paths or window identities.

A tile can extend at most two points beyond the bottom or right physical screen edge if the visible part exactly matches the tile and intersects no other panel. An interior seam, the rail, a wrong origin or another display cannot absorb the extra points. All other frame checks still apply.

The close counters under `login.latest.closes` separate requested closes from verified retirements. A missing reply can still be resolved by a later observation. Optional `focusReturned`, `focusWithheld` and `focusUnconfirmed` report explicit focus interventions. A window macOS already focused requires no raise. `login.latest.tiling.missingToReflowNS` stops at the verified geometry commit, before the new focus hit and before visible presentation.

## Recovery without working shortcuts

After a crash open **Halcyon WM** in your Applications folder or run the following commands.

```sh
cd ~/projects/halcyon
tools/apps.sh repair wm
tools/apps.sh status
```

Repair uses the verified installation. An active writer stays in place. After repeated topology failures, an explicit repair can restart a dormant guardian if an independent probe passes and a second check confirms the writer lease is free. This is also available as `tools/wm.sh relaunch`. A broken signing identity, a missing grant or an unsupported display configuration needs separate attention. Never start a second manager.

The following proof predates the one-way cutover. Its timed commands and vendor return controls have been removed. Its costs remain part of the [historical series](../../performance/wm/README.md).

## Earlier D31 timed proof on the Mac

At [`d5b6fd3`](https://github.com/nkuhanas/halcyon/commit/d5b6fd32905aff1e132d8e40137071daf7f9976f), the automatic return took **3.576 seconds from the start of the pause**, including 167 ms to resume and check the mode. The native writer registered all 56 existing shortcuts after release. Two disposable standard windows in another process went through 13 verified steps and 22 changed frames. All 12 original window frames matched within two points after return. Both visible workspace assignments, window homes, frontmost app and the original AeroSpace and bar processes were preserved. The number of existing AeroSpace command clients returned to its starting value. Zero trial processes remained.

```text
AeroSpace enabled · native writer reaped · 3576 ms handoff including return
PASS · 13 layouts · 22 frame changes · 56 shortcuts
```

| Question | Evidence | Limit |
| --- | --- | --- |
| Can the running WM release and resume? | One supervised off/on handoff, continuous mode guard, independent subscription after return and fresh publication | No vendor crash, reboot, lock, sleep or unplug during the live interval |
| Can Swift control another app's real windows? | Tile, split, swap, solo, restore, transfer, switch, send back, return, fullscreen, unmask, float and retile through AX and CG readback | Two disposable AppKit windows. No unattended edits of the owner's apps |
| Did owner windows keep their homes? | 12 unique AX/CG joins, private publication before and after, same two displays | Coverage of the accepted set. No proof of arbitrary apps, native Spaces or complete membership |
| Will my keyboard work? | Generated Karabiner matched the installed copy. All 56 deployed AeroSpace bindings matched the routes. All 56 registrations succeeded. 83 historical emissions checked offline | No injected keys. Physical delivery, first-match exceptions, focus changes and pointer feel still need owner use |
| Will it recover if stuck? | Real child-process faults against a fake incumbent, including stalled/dead controller, early cancel, ambiguous pause, missed registration and failed recovery | The live proof exercised normal cleanup. No destructive crash injection on the active desktop |
| Did that proof authorize deployment? | D31 kept AeroSpace as the default. D32 later authorized the installation described above. | The original proof included no login migration |

[Performance and sources](../../performance/wm/README.md) · [Owner scope D31](../../../deltas/HAL-DELTA-0010.md) · [Implementation](../../../apps/wm-session/Executor.swift) · [Deterministic desktop](../../../packages/wm/OwnerDesk.swift)

## Current limits

- One or two independent displays. Mirrors and larger arrangements are unqualified. Sleep and lock suspend work. Wake requires a stable, unlocked console. A different topology needs another fresh controller.
- [Halcyon Input](../../../deltas/HAL-DELTA-0030.md) handles physical input including the Moonlight switch. Only deliberate workspace navigation is eligible as a stream-time owner command. The one-surface [stream fit](../../../apps/wm-session/Stream.swift) is independent of input. Other arrivals, hover, application controls and launch attention wait for a local foreground.
- A launch ticket identifies a destination independently of permission to focus. A late window may join its original slot without being raised. A new sibling covering another window needs a [unique AX/CG binding](../../../apps/wm-session/WindowJoin.swift). An unresolved overlap with no retained handle remains ambiguous.
- A seed can reconstruct separable splits. Overlapping groups may need a balanced layout. Original split history and masks cannot always be recovered from frames.
- The original owner uses Ghostty, Yazi, Firefox and Obsidian. Firefox needs an unambiguous profile match. File reveal is a separate workflow. [D53](../../../deltas/HAL-DELTA-0032.md) dropped the Firefox PWAs. Close invokes the ordinary close button and respects save prompts and configured exclusions. Steam is the one exception, by the owner's choice: its windows cannot be closed, so the chord quits Steam as Cmd+Q would. It cannot discard work or terminate an application by force.
- No protocol can make cross-application changes atomic. A grant ends on disputed writes. The supervisor can start a new native session with new observations. No fallback writer, external activation command, agent mutation authority, screen capture or input injection is part of recovery.

Apple Silicon, macOS 26, Swift 6.3.3, Swift 6 strict concurrency, SDK 26.5. [Verification](../../../tools/verify-wm.sh) uses fixtures, private IPC and disposable workers. [Current release costs](../../performance/wm/cutover/README.md) distinguish normalized routing, live frame readback and process consumption.
