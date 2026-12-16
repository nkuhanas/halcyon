# Try Halcyon as the window manager

AeroSpace still starts at login. Halcyon can take its place for **one timed session** and give it back. This changes real windows. Both managers use the same Karabiner chords. No dotfile, service, app registration or theme change is needed.

**Before starting**, save your work, stop sharing your screen and leave Moonlight in the background. AeroSpace briefly brings parked windows onscreen as it releases control. Do this from a local terminal with existing Accessibility access. Halcyon will refuse if access is missing. It never prompts for it.

```sh
cd ~/projects/halcyon
tools/wm.sh rehearse
tools/wm.sh trial 60
```

`rehearse` checks the current window identities, screen assignments, rail anchors, launch context and independent controller, then stops **before** release. A transient refusal is safe. If you just changed workspaces, let the existing watcher settle and try it again. `trial` accepts 5–300 seconds. The deadline includes startup. There is no indefinite mode.

## First minute

1. Look for the countdown and **Restore AeroSpace** button. The upper workspace controls now belong to Halcyon. The rest of the running bar stays in place. If the bar's own slot geometry is unavailable, use the auxiliary row below it.
2. Press your usual physical Command plus a number, then return. Try Caps or Option plus a number for the other bank. The zero key means 10 or 20. An empty slot has a Halcyon launch window to keep typing away from parked apps.
3. On a workspace with two tiles, try your usual directional focus and move chords. Toggle solo twice. Float a window, move it by hand, then tile it again. Try this with disposable work first. Local fullscreen stays in the workspace.
4. Click **Restore AeroSpace** on either display. You can also wait for the timer, press Ctrl-C in the controlling terminal or run `tools/wm.sh restore` from a second local terminal. Confirm `tools/wm.sh status` prints `AeroSpace · enabled   Halcyon WM · clean`.

**Rollback restores WM ownership.** It cannot undo application actions, typing, a document close or a new launch. AeroSpace resumes its retained tree and reconciles any apps you opened or closed. Treat Halcyon workspace changes as temporary. Never test a close on something you need. No application closes, real launches or owner-window AX writes are part of the automated proof.

When control returns, the terminal reports completed transactions, changed frames and, when available, guardian and writer cost. Owner timing covers only verified layout commands from receipt through frame readback. It excludes physical key delivery, focus acknowledgement and visible presentation. With `trial 60 --stats` an extra JSON line gives queue time, time to first frame-port submission for layouts with writes and time through readback. These are nanoseconds, nearest rank, with a cap of 2,048 samples and an omitted count. Small samples are descriptive. No keys, names or window identifiers are recorded. A completed layout count includes initial acquisition and maintenance.

## Recovery without the window manager

The terminal command is the guardian. The AppKit controller is its child. The guardian can stop a stuck controller and verify its exit without asking the controller to work. A private recovery record survives simultaneous failure. A recovery request identifies only the matching registration of AeroSpace. Repeated requests on a clean session do nothing.

```sh
cd ~/projects/halcyon
tools/wm.sh restore
tools/wm.sh status
```

If the checkout or build is unavailable, ensure the Halcyon WM processes have exited before using AeroSpace's independent recovery command. The login bar is a different program and should stay up.

```sh
pgrep -x halcyon-wm
# Only after the preceding command returns no PIDs, with AeroSpace still running
/opt/homebrew/bin/aerospace enable on
```

If the incumbent itself quit, there is no retained in-memory tree to restore. After the native writer has exited, open AeroSpace normally. Its own recovery applies. Halcyon refuses to silently launch or substitute a different instance. A stale record referencing a different incumbent warrants inspection before a new trial. No automated toggle or vendor restart is used.

## What was tried on the Mac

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
| Can I leave this enabled? | **Keep AeroSpace as the default.** The owner trial is the next compatibility check | No permanent deployment or startup migration |

[Performance and sources](../../performance/wm/README.md) · [Owner scope D31](../../deltas/HAL-DELTA-0010.md) · [Implementation](../../../apps/wm-session/Executor.swift) · [Deterministic desktop](../../../packages/wm/OwnerDesk.swift)

Since the live test, the owner path also checks focus identity and activation again at dispatch, suppresses late launch attention, and records timing. Empty slots follow the selected bank and allow a bounded transition to the new app. A foreground check protects Moonlight separately from window discovery. The guard drains an already-sent receipt even if the controller exits at the timer boundary. A missing receipt or an interrupted batch still fails. The updated code passed headless checks including 15 supervisor cases. The live test remains attached to its original revision. No repeated handoff is implied.

## Practical differences

- Halcyon uses two configurable ten-slot banks and the R7 Swift planner. A single display can show either bank. The session refuses mirrors, more than two screens, unknown occupied slots or ambiguous window identities. Display changes, sleep, a lost subscription or a conflicting writer retire the session. A reconnect starts a new session. Activating Moonlight ends the trial even if its window was outside the import. Return to AeroSpace before streaming.
- A fresh rail table supplies candidate homes, never complete WM membership. Entry requires explicit claims by slot, matching process lifetimes, unique AX elements, corresponding normal-layer CG numbers and consistent geometry. Hidden, minimized, nonstandard, stale and ambiguous windows can block adoption. An existing internal stash such as solo or workspace 0 may need to be cleared through normal use before a trial.
- Halcyon recovers separable splits using post-release frames. Overlapping groups get a deterministic balanced layout. Original vendor split history, masks, arbitrary floating flags and proportions are unavailable. Movement can expose app-specific size constraints. An unverified effect stops the trial. The original incumbent remains the recovery authority.
- Eligible new windows can be adopted and surviving tiles reflow after removal. A shared census plus launch/activation notifications feed discovery. A foreground change, a short-lived launch ticket and workspace membership are separate facts. A late window may join its original slot without being raised. The in-house control path does not warp the pointer or emulate a keypress.
- Only deliberate actions in an interactive session can request app launch or close. Ghostty uses the linked config. The file action opens Yazi at home. The browser uses the configured Firefox profile selector and refuses an ambiguous match. Obsidian uses its normal application bundle. The file-manager selector's alternate backends and legacy PWA launchers are outside this trial.
- Close uses the focused window's ordinary close button. It respects save prompts. Forced termination, clearing shell jobs, Discord background parking, automatic last-window quit, special Moonlight shutdown and restoration by Spotlight remain with the incumbent. Discord and Moonlight close requests are withheld. Keep the existing rollback option for these workflows.
- This is a foreground test of the owner path. New shortcut presses during the disposable proof end the exercise. No remote control, agent authority, persistent observer, new keyboard layer, screenshot, hidden service or network socket is added.

## Build, checks and implementation notes

Apple Silicon, macOS 26, Apple Swift 6.3.3, Swift 6 strict concurrency, macOS SDK 26.5. `tools/wm.sh` builds the relevant release product before starting. `restore` and `status` use the existing binary directly. Run `tools/verify-wm.sh` for headless checks. The separate `tools/wm.sh prove` is **a real disruptive handoff** with two disposable windows and a nine-second dispatch ceiling. Never include it in a build or automated verification. Repeating that live check requires an explicit choice.

The pinned [server](https://github.com/nikitabobko/AeroSpace/blob/381b3e2b6436024636138a3df11d2922860b1830/Sources/AppBundle/server.swift) handles subscriptions before its normal command session. [EnableCommand](https://github.com/nikitabobko/AeroSpace/blob/381b3e2b6436024636138a3df11d2922860b1830/Sources/AppBundle/command/impl/EnableCommand.swift) and [mode registration](https://github.com/nikitabobko/AeroSpace/blob/381b3e2b6436024636138a3df11d2922860b1830/Sources/AppBundle/config/HotkeyBinding.swift) explain the reversible pause. [Layout refresh](https://github.com/nikitabobko/AeroSpace/blob/381b3e2b6436024636138a3df11d2922860b1830/Sources/AppBundle/layout/refresh.swift) explains the exposure of parked windows. The only vendor vectors available to this boundary are a passive mode subscription, explicit `enable --fail-if-noop off` and idempotent `enable on`. Both executables are pinned and rechecked. No fork or vendored WM code.

The guard and worker use an inherited socket pair. The guard claims recovery before pausing. The worker separately confirms disabled mode. Both keep a subscription and verify liveness. The controller registers the complete hotkey set or releases everything. One serial executor handles retained AX references with messaging timeouts. The control plane rejects stale lifetime and topology evidence, checks authority again at dispatch and accepts a plan only after separate AX and CG readback. The guard waits for child exit before restoring. No protocol can make a collection of cross-app AX operations atomic or close the race with an unrelated external writer. A simultaneous loss of both processes, hung WindowServer, a permission revocation or a crashed incumbent can require manual recovery.
