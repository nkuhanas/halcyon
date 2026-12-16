# Halcyon WM at login

[D32](../../deltas/HAL-DELTA-0011.md) authorizes the installed Swift manager now and at login. [D31](../../deltas/HAL-DELTA-0010.md) covers the earlier timed handoffs. The bar and the manager have separate processes and launch items. Click the clock to see which manager is supplying workspaces. The panel updates in place on a fallback. **WM unavailable** means the bar lacks a usable page. Check both managers below before trying to restart one.

```sh
cd ~/projects/halcyon
tools/wm.sh status
tools/wm.sh login-status
tools/bar.sh status
```

After a warm switch look for **AeroSpace · disabled**, **Halcyon WM · active**, **56 shortcuts**, **Login selection · native** and **Workspace source · Halcyon WM**. After a fresh login AeroSpace can be absent. A stopped writer can leave the next login set to native. Check both commands.

## Everyday use

- Physical Command plus a digit selects 1–10. Caps/Option plus a digit selects 11–20. Zero selects 10 or 20. The built-in display takes the first bank when available. On one display the rail shows the selected ten-slot bank and switches pages on a cross-bank chord. The 83 historical Karabiner emissions still map to the same 56 receivers.
- On an empty workspace the only visible surfaces should be your wallpaper and bar. A clear, borderless one-point key receiver behind the rail prevents typing into a parked application. It has no label, buttons, mouse handling, logging or key forwarding. Caps+Return opens Ghostty. Caps+E opens Yazi. A process-specific grace interval covers activation before the new window appears.
- On a wide tile, put the pointer in its left or right half. On a tall tile choose the top or bottom half. Caps+Return splits that leaf. Ties choose right or down. Close reflows surviving siblings. Hover follows real movement without cursor warping. Solo and local fullscreen preserve the workspace.
- Try 1 → 10 → 1 → 10 quickly. The last number should win even when a previous app finishes activating late. The bar accepts verified state for the current selection. During rapid input, superseded slots need not flash on the bar.
- The display controls belong to the real 34-point bar. There is no separate overlay or resident countdown. The [local link](../../../integrations/bar-session/NativeRail.swift) checks both peers and the private writer lock. A selection must carry the current session and revision, a rising sequence and age below 200 ms. A page expires at four seconds. A stale page cannot dispatch a compatibility command while native ownership is armed.

## Floating windows

Press **Caps+V** or **Option+V** on a window. Move and resize it normally. Clicking the exposed part of a tile should let you type in that tile while the float remains above it. Switch away and back to check its workspace and last on-screen frame. Sending a float to another workspace keeps its latest position and size on that display. A send across displays translates the offset from the work area in points and clamps it to fit the receiving display. Toggle again to put it back into the layout. Solo and local fullscreen can temporarily hide it.

[D34](../../deltas/HAL-DELTA-0013.md) defines this order relative to managed tiles. Halcyon checks the current focus, exact window lifetimes, front-to-back order and workspace membership. It waits through drags and ignores streams, dialogs, masked surfaces and unrelated workspaces. The [order adapter](../../../apps/wm-session/FloatingOrder.swift) uses the existing shared observation lane. A repair can raise one float at a time without requesting activation. An unchanged order at the deadline blocks repetition until the state changes. A new owner action cancels remaining steps. An app can refuse a raise or change its own key window. See `tools/wm.sh status` for verified and unconfirmed raises. A transient overlap is possible while macOS processes a click.

## Installation and upgrade

**This changes real windows.** Save work and stop sharing your screen. Select an occupied slot per display in AeroSpace, release the mouse buttons and return to a local app. Parked windows can briefly appear during a change of owner. Use the matching dotfiles, their shared startup hook and the [installed login bar](../IndependentBar/README.md). Keep AeroSpace installed, with its own `start-at-login = false`. Only one login selection should start a WM.

```sh
tools/verify-wm.sh          # offline
tools/wm.sh login-status
# For a release change on the installed native setup only, first return
# to the compatibility writer with tools/wm.sh rollback.
tools/wm.sh prepare        # upgrade using the installed signing identity
tools/wm.sh login-check    # transient launchd context, no frame writes or prompts
tools/wm.sh enable         # preflight, rehearsal, handoff, writer and bar confirmation
tools/wm.sh status
tools/bar.sh status
```

### Keeping Accessibility across updates

[D33](../../deltas/HAL-DELTA-0012.md) covers this per-user identity. An ad hoc signature changes with the executable. The [macOS designated requirement](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements) for that build can contain just its code hash. To opt in to a repeatable personal identity, provision exactly one self-signed, non-CA code-signing certificate named **Halcyon WM Local Development** with its private key in the current user's login Keychain. Use Keychain Access Certificate Assistant or managed local provisioning. Restrict the key to signing, protect it from export and limit automatic private key use to Apple's code signer. The key must remain private. A process with access to this signing key could impersonate this local app. This is a personal build, unsuitable for distribution.

With the backup manager active, run `tools/wm.sh prepare --local-signing` **once**. This signs even if the source binary is unchanged. The installer stores a SHA-256 pin of the public certificate in the local installation manifest, checks the embedded certificate and requires the normal identifier-and-leaf designated requirement. Subsequent `tools/wm.sh prepare` upgrades use the pin automatically. A missing, duplicated or changed signing identity blocks replacement. No implicit downgrade, Keychain provisioning, trust changes or permission resets. Keep the installation manifest. A fresh installation without the opt-in retains the ad hoc behavior. Check `tools/wm.sh login-status` for **Signing · pinned local certificate**.

During signing, macOS can ask for access to the private key. Check that the requester is Apple's `codesign` using the intended local key. [Keychain access choices](https://support.apple.com/guide/keychain-access/kyca1243/mac) apply to that key. Keep passwords in the system dialog. The installer waits up to five minutes with the old bundle in place. If signing exits or times out, cancel any leftover prompt before retrying. Only authorize an active signing request for this key. It never needs a password on its command line. Key permission and app Accessibility are independent.

The owner grants Accessibility to **Halcyon WM.app** under System Settings → Privacy & Security → Accessibility. Keep the current grant across updates signed by the pinned certificate. An identity change, such as the initial transition from an ad hoc build to the certificate, can require a fresh entry. Only in that case remove the old **Halcyon WM** row with **−**, choose **+**, press **⌘⇧G**, enter `~/Applications/Halcyon WM.app` and enable the newly added row. Return to an ordinary local application and repeat `tools/wm.sh login-check`. Toggling the old row can leave the old signature in place. A successful Terminal rehearsal alone does not verify the launch item. Keep AeroSpace active until `login-check` passes. Do not edit the permissions database. A failed activation attempts to return to the compatibility writer.

The LaunchAgent runs once per Aqua login without KeepAlive. A fresh login with no incumbent starts with empty banks and discovers arrivals. It cannot reconstruct unpublished homes from an earlier session. The shared desktop hook starts the existing background apps once per login. The compatibility hook keeps its own Finder behavior. Native startup requests no additional Finder access. A warm transition checks the published homes twice against matching AX and WindowServer identities. It arms the recovery guard, disables AeroSpace, acquires the shortcuts, verifies placement and requires a responding bar. The dormant incumbent and two mode streams cost memory. See [resident samples](../../performance/wm/resident/README.md).

## What happens when you press another number

[OwnerInbox](../../../apps/wm-session/OwnerInbox.swift) retains one pending request. The next absolute selection replaces it. Suspended sessions discard pending work. The serial [placement lane](../../../apps/wm-session/Transactions.swift) checks the destination before and between window reads, before retry waits, before each move, after slow validation and before commit. A superseded response cannot publish the old selection or request late focus. Activation changes from a previous switch do not invalidate an absolute destination. Close and other target-specific commands still require the original focused lifetime and activation.

An AX message already in flight cannot be recalled. Check the latest destination before each resize and each position change. After a timed-out message, look for independent AX and WindowServer evidence of that attribute. A newer destination can preempt this wait. The final layout still requires a separate full-frame check.

If a switch still has an uncertain result, take two fresh matching observations for the same window lifetimes. Only continue if every change can be explained by the submitted work. Complete the remaining moves for the current destination or verify the previous workspace, reversing only Halcyon's own moves if necessary. Preserve original floating positions. Never repeat a disputed write. A second unresolved move, lost identity, inconsistent observations or loss of authority still ends the handoff.

A separate rule covers a window matched to a resident launch ticket. When an attempted tile has a confirmed size mismatch and the new window remains larger than requested, it may stay floating entirely within the intended visible work area. Restore any changed sibling to its previous verified frame and check the whole layout again. A hidden workspace, an arbitrary external window or a move without sufficient evidence cannot use this exception. The split counter excludes this outcome.

When the existing leaf stays larger than its half, [the sibling check](../../../apps/wm-session/SiblingFit.swift) instead computes a new split at its observed edge. Require two identical fresh cuts, the original workspace and lifetimes, a matching incoming tile, a single shared boundary and unchanged unrelated frames. Move only that boundary. If the remainder falls below the window discovery floor, keep the new window floating at its verified position and restore its neighbor. The final proposal always needs another complete readback. No app name, minimum width or workspace number is a sizing rule. [Fixtures](../../../tests/wm/SiblingFit.swift) cover both orderings, both axes, negative origins, mixed scales, a folded bank, leaving and returning, closing the new window and eight unsafe readbacks.

After an acknowledged partial navigation, only another absolute destination can continue. Membership changes and window closes require their own evidence. If retirement is unresolved before dispatch, a selection can wait for another observation. A newer number still replaces it. There is no background replay of a close, launch or uncertain write.

`tools/wm.sh status --json` reports aggregate counts under `login.latest.navigation`. Received selections can coalesce before dispatch or be superseded in flight. Deferred counts waits, which can overlap terminal outcomes. Verified means frame commit, not presentation or a focus acknowledgement. The input time series covers successful layouts only. `login.latest.recovery` counts resumed layouts, switches that retained the prior workspace and constrained launches admitted as floats. `lastIssue` is the latest issue that entered recovery. A restored prior workspace counts as a withheld destination. Sampling does not retain key sequences or window identifiers.

### Closing and reopening a terminal

A stale offscreen WindowServer row can outlive an exited Ghostty process. Require independent observations before removing a window. For each lifetime, distinguish a confirmed exit, a visible contradiction and a window that is still alive but no longer visible. An invisible window with no confirmed exit leaves the active tree after two observations at least 90 ms apart. Keep its logical home, floating state and handle in the same bounded inventory. Returning requires the original process birth and AX element, a fresh generation and matching WindowServer evidence. It cannot inherit another application's home or focus. A continuously inconsistent **visible** handle still has a 650 ms safety deadline.

Caps+Return or Caps+E may wait in the single existing request slot while a window closes or the previous launch settles. Keep the original workspace and 700 ms deadline. A chord that arrives during an active workspace switch requires that exact destination to commit. Recheck local attention and the latest intent before dispatch. Navigation replaces a waiting launch. A close or launch already sent never goes back in this slot. An exited process, failed callback or expired match frees the launch slot without claiming placement.

Moonlight pauses departure evidence. Explicit local navigation can ask for another observation while streaming. A retirement requiring reflow waits for local control. The same unexamined loss cannot release and immediately requeue the request. Pending navigation expires at 1,200 ms.

When the last window closes, a waiting local launch still needs the observed empty page. Publish that page to the rail. Let the invisible key receiver protect it only while the slot, activation and deadline still agree. If another app takes focus, a late update cannot take it back. An outstanding workspace switch suppresses the old page. Every launch checks stream reservation at dispatch, including Caps+E and Caps+Return.

The login receipt counts launch commands received by the local handler, requests sent to macOS, process matches and placements separately. A busy queue, waits before dispatch, displacement and expiry during a wait have their own counters. A launch withheld by the executor records its last blocker, such as focus, destination or stream ownership. Repeated waits can belong to a single command. These totals cannot prove physical keyboard delivery. They contain no app names, input text, file paths or window identities.

A tile can extend at most two points beyond the bottom or right physical screen edge if the visible part exactly matches the tile and intersects no other panel. An interior seam, the rail, a wrong origin or another display cannot absorb the extra points. All other frame checks still apply.

## Recovery without working shortcuts

```sh
cd ~/projects/halcyon
tools/wm.sh restore       # current session only
tools/wm.sh status
# For AeroSpace at subsequent logins as well
tools/wm.sh rollback
tools/wm.sh login-status
```

The independent guardian stops the AppKit writer, checks that it exited and releases ownership before resuming AeroSpace. On an independent cold start it can open the installed backup after releasing native handles. A failed or unverifiable batch is never silently accepted. Check the latest failure, restoration counts and current mode. An app can constrain a requested size or position. Parking, stream and visible-origin failures are recorded separately. Recovery cannot undo typing, a document close or a launch. It cannot reproduce a lost incumbent's in-memory tree.

If the checkout is unavailable, the installed binary accepts `status` and `restore`. If neither works, first confirm `pgrep -x halcyon-wm` returns no process. Only then use `/opt/homebrew/bin/aerospace enable on` for a running incumbent or open AeroSpace if absent. Never run two writers. SketchyBar has no role in WM recovery.

## Optional timed test

With AeroSpace enabled, `tools/wm.sh rehearse` stops before release. `tools/wm.sh trial 60 --stats` is a separate consequential trial. Its 5–300 second deadline includes startup. Click **Restore AeroSpace**, interrupt the controlling terminal or wait for automatic return. The login WM has no such timer. Timings cover verified owner layouts from receipt to readback, excluding key delivery and visible presentation. The first 2,048 samples are retained with an omitted count.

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

[Performance and sources](../../performance/wm/README.md) · [Owner scope D31](../../deltas/HAL-DELTA-0010.md) · [Implementation](../../../apps/wm-session/Executor.swift) · [Deterministic desktop](../../../packages/wm/OwnerDesk.swift)

Since the live test, the owner path also checks focus identity and activation again at dispatch, suppresses late launch attention, and records timing. Empty slots follow the selected bank and allow a bounded transition to the new app. A foreground check protects Moonlight separately from window discovery. The guard drains an already-sent receipt even if the controller exits at the timer boundary. A missing receipt or an interrupted batch still fails. The updated code passed headless checks including 15 supervisor cases. The live test remains attached to its original revision. No repeated handoff is implied.

## Practical differences

- Halcyon uses two configurable ten-slot banks and the R7 Swift planner. A single display holds both banks and shows the selected ten numbers. The session refuses mirrors, more than two screens, unknown occupied slots or ambiguous window identities. A changed topology, a lost subscription or a conflicting writer can retire the session. Resident sleep and lock suspend work. Resume requires a stable, unlocked console with matching topology. Start in a local app. Once active, selecting Moonlight need not end the session. Karabiner keeps its existing physical Command+Q switch between remote and local keys. In Moonlight, Halcyon accepts only deliberate workspace navigation from the rail or locally routed chords. It suspends hover focus, adoption, app controls and launch attention. Use the rail or return to local keys before using the usual workspace chords. A locked session still ends the trial.
- A fresh rail table supplies candidate homes, never complete WM membership. Entry requires explicit claims by slot, matching process lifetimes, unique AX elements, corresponding normal-layer CG numbers and consistent geometry. Hidden, minimized, nonstandard, stale and ambiguous windows can block adoption. An existing internal stash such as solo or workspace 0 may need to be cleared through normal use before a trial.
- Halcyon recovers separable splits using post-release frames. Overlapping groups get a deterministic balanced layout. Original vendor split history, masks, arbitrary floating flags and proportions are unavailable. Movement can expose app-specific size constraints. An unverified effect stops the writer. The original incumbent remains the recovery authority.
- Eligible new windows can be adopted and surviving tiles reflow after removal. A shared census plus launch/activation notifications feed discovery. A foreground change, a short-lived launch ticket and workspace membership are separate facts. A late window may join its original slot without being raised. The in-house control path does not warp the pointer or emulate a keypress.
- Only deliberate actions in an interactive session can request app launch or close. Ghostty uses the linked config. The file action opens Yazi at home. The browser uses the configured Firefox profile selector and refuses an ambiguous match. Obsidian uses its normal application bundle. The file-manager selector's alternate backends and legacy PWA launchers are outside this trial.
- Close uses the focused window's ordinary close button. It respects save prompts. Forced termination, clearing shell jobs, Discord background parking, automatic last-window quit, special Moonlight shutdown and restoration by Spotlight remain with the incumbent. Discord and Moonlight close requests are withheld. Keep the existing rollback option for these workflows.
- Live controls are restricted to the owner path. New shortcut presses during the disposable proof end the exercise. There is no remote listener, agent authority, input injection or screen capture. Login operation is explicit.

## Build, checks and implementation notes

Apple Silicon, macOS 26, Apple Swift 6.3.3, Swift 6 strict concurrency, macOS SDK 26.5. `tools/wm.sh` builds the relevant release product before starting. `restore` and `status` use the existing binary directly. Run `tools/verify-wm.sh` for headless checks. The separate `tools/wm.sh prove` is **a real disruptive handoff** with two disposable windows and a nine-second dispatch ceiling. Never include it in a build or automated verification. Repeating that live check requires an explicit choice.

The pinned [server](https://github.com/nikitabobko/AeroSpace/blob/381b3e2b6436024636138a3df11d2922860b1830/Sources/AppBundle/server.swift) handles subscriptions before its normal command session. [EnableCommand](https://github.com/nikitabobko/AeroSpace/blob/381b3e2b6436024636138a3df11d2922860b1830/Sources/AppBundle/command/impl/EnableCommand.swift) and [mode registration](https://github.com/nikitabobko/AeroSpace/blob/381b3e2b6436024636138a3df11d2922860b1830/Sources/AppBundle/config/HotkeyBinding.swift) explain the reversible pause. [Layout refresh](https://github.com/nikitabobko/AeroSpace/blob/381b3e2b6436024636138a3df11d2922860b1830/Sources/AppBundle/layout/refresh.swift) explains the exposure of parked windows. The only vendor vectors available to this boundary are a passive mode subscription, explicit `enable --fail-if-noop off` and idempotent `enable on`. Both executables are pinned and rechecked. No fork or vendored WM code.

The guard and worker use an inherited socket pair. During warm migration the guard claims recovery before pausing. The worker separately confirms disabled mode. Both keep a subscription and verify liveness. The controller registers the complete hotkey set or releases everything. One serial executor handles retained AX references with messaging timeouts. The control plane rejects stale lifetime and topology evidence, checks authority again at dispatch and accepts a plan only after separate AX and CG readback. The guard waits for child exit before restoring. No protocol can make a collection of cross-app AX operations atomic or close the race with an unrelated external writer. A simultaneous loss of both processes, hung WindowServer, a permission revocation or a crashed incumbent can require manual recovery.
