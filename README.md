# Halcyon

Halcyon is a native Swift desktop suite and agent control plane for macOS. The reusable software lives here. An owner's [private profile](profiles/README.md) chooses shortcuts, workspace banks, routing, pointer defaults, widgets, integrations and appearance. The migration extracts durable behavior from the macOS dotfiles. Personal choices stay local.

## Change your desktop

Click the **clock → Halcyon Settings…** for [keyboard shortcuts](profiles/README.md#keyboard), mouse and trackpad tuning, appearance, workspace information, recent activity, file handling, power, clipboard and login apps. Select a device, change its controls and choose **Apply changes**. Test the result in the panel. Closing Settings leaves Input running. [Device matching, verification and setup](profiles/README.md#mouse-and-trackpad).

In **Keyboard**, pick two actions to swap all their shortcuts, then **Apply changes**. **Both Shift keys + Esc** restores ordinary Mac keys without turning off the pointer service. Resume with `tools/apps.sh keyboard enable`. See the [native cutover](docs/deltas/HAL-DELTA-0030.md) and [measured costs](docs/performance/keyboard/README.md).

For desktop defaults and allowed routes, edit `profiles/local/profile.json`. Physical positions and application exceptions live in `profiles/local/keyboard.json`. The checkout ignores `profiles/local/`. A clean clone has a paired [desktop](profiles/example.json) and [keyboard](profiles/keyboard.example.json) example. Login apps read checked private snapshots.

```sh
tools/apps.sh status                  # signed apps, live profile and health
tools/apps.sh input verify            # check attached devices against the active driver
tools/apps.sh keyboard status         # keyboard health, WM admission and timing
tools/apps.sh keyboard check          # validate the physical map and native actions
tools/apps.sh system status           # read power, network and clipboard health
tools/apps.sh profile check           # validate edits without switching
tools/apps.sh profile apply           # refresh enrolled apps after an edit
tools/apps.sh repair all              # reuse installed apps
tools/apps.sh update all              # build, sign, verify and update installed apps
```

Click the **clock** or use **Theme** in a simulator or shadow window. [Rooftops](docs/design/rooftops/README.md) uses a flat rail with Poimandres Storm, Ivory and Catppuccin Mocha. The palette applies across open Halcyon surfaces for that profile. The choice persists across launches. No theme action changes macOS appearance, app contents or wallpaper.

[Shared signing](docs/deltas/HAL-DELTA-0015.md) · [Product and profile](docs/deltas/HAL-DELTA-0016.md) · [Replacement costs](docs/performance/README.md)

## Power, Clipboard and System

- **Right-click the sun or moon** for an hour of awake time. Use **Power** (⌘7 in Settings) for other durations. Left-click or **Caps+I** changes the system-wide sleep setting, which can persist after shutdown.
- **Clipboard** (⌘8) lets you enable local history until Input quits. History starts off. Yazi **y** still works with history off. A confirmed file copy can arm one browser **Fn+V**.
- **System** (⌘9) shows the network and the apps in the [private startup plan](profiles/README.md#system). Check the configured exit, open a missing app or turn off next-login actions there.

[Control and privacy guide](docs/phases/Services/README.md) · [Decision D52](docs/deltas/HAL-DELTA-0031.md)

## Files and Yazi

Press **Caps+E** for a new Yazi window. Use **Clock → Halcyon Settings → Files** to open a folder, manage file types or choose workspace reuse. Click **Yazi** on a saved capture to reveal it. Local managed sessions follow the active Halcyon palette. The original standalone Yazi configuration stays in place.

On the qualified Mac, **Show in Finder** through the system viewer and `open -R` reached Yazi. Plain folder opens still reached Finder. Check the two routes independently with `tools/apps.sh files status`. For a direct folder request use `open -a "Halcyon Files" "$PWD"`.

[Files guide](docs/phases/Files/README.md) · [Decision and evidence](docs/deltas/HAL-DELTA-0028.md) · [Measured startup cost](docs/performance/files/README.md)

## Activity and Capture

**Right-click the clock** for recent activity or issues across Halcyon. Left-click for settings and themes. Muting the bar's alerts keeps logging on. To triage a problem, run `tools/apps.sh log --issues --since 2h`. Add `--follow` during reproduction or `--json` for structured output.

Open **Halcyon Capture** for the [mode chooser](docs/design/rooftops/README.md#one-marker-for-capture). Hover or use **←** and **→** to move the diamond. Click or press **Return** to choose a mode. **Esc** dismisses the panel. In the original owner profile, **Caps+S** selects a region or Space then a window, **Caps+A** takes the pointer display, **Caps+R** selects or stops an MP4 and **Caps+Fn+S** selects a GIF. Capture runs on demand. The camera-housing card shows elapsed time and Stop. The local inspector can inspect a named file and extract a frame without starting a screen session.

[Controls and previews](docs/phases/SuiteUI/README.md) · [Native UI engine](docs/decisions/HAL-ADR-0002.md) · [Performance](docs/performance/ui-capture/README.md) · [Capture decision](docs/deltas/HAL-DELTA-0017.md) · [Activity decision](docs/deltas/HAL-DELTA-0018.md) · [UI and events](docs/deltas/HAL-DELTA-0019.md)

## Use the native window manager

Halcyon WM owns the migrated desktop and starts at login. The bar shows the writer’s workspace state. In the original owner profile, physical Command plus a digit selects 1–10, Caps/Option plus a digit selects 11–20, and zero means 10 or 20. The latest selection wins. Repeated settled selections keep the outline steady. The owner profile carries the cursor across displays at the same relative position. On close, the WM checks the tile under the cursor after reflow. A [two-point gradient](docs/phases/SuiteUI/README.md#focus-outline) marks the focused window. Click the clock and use **Focus outline** to toggle it. Empty workspaces show the wallpaper. Press Caps+Return for Ghostty or Caps+E for Yazi.

```sh
cd ~/projects/halcyon
tools/wm.sh status          # live owner, close counts and held operations
tools/wm.sh login-status    # selected login manager and installed build
tools/bar.sh status         # rail and source
```

**After a crash, open Halcyon WM** in your Applications folder or run `tools/wm.sh relaunch`. The bar and login job stay native. A failed close remains unconfirmed until independent evidence arrives. Never start a second WM. Deploy a tested, certificate-signed patch with `tools/apps.sh update wm`.

[Controls, upgrade and recovery](docs/phases/WindowManager/README.md) · [Navigation and reflow costs](docs/performance/navigation/README.md) · [Cutover measurements](docs/performance/wm/cutover/README.md) · [Owner decision D35](docs/deltas/HAL-DELTA-0014.md). Run `tools/verify-wm.sh` for headless checks.

## Use the native bar

Halcyon draws one bar per display and starts at login on the owner's Mac. **Click the clock** to choose Poimandres Storm (default) or Catppuccin Mocha. **Click RAM** to see processes by physical footprint, largest first. Choose **End…** to review the target. Force Quit can discard unsaved work.

[![Poimandres Storm on the built-in display, example values](docs/phases/IndependentBar/built-in.png)](docs/phases/IndependentBar/README.md)

```sh
tools/bar-login.sh status   # registration and release check
tools/bar.sh status         # displays, banks, theme and health
tools/bar.sh stop           # stop until next login
tools/bar.sh start          # resume the installed bar
```

[Use the bar controls](docs/phases/IndependentBar/README.md) · [Performance by release](docs/performance/README.md) · [Decisions](docs/deltas/README.md). Run `tools/verify-bar.sh` for offline checks. Use `tools/bar-login.sh enable` for initial installation and `tools/apps.sh update bar` for enrolled updates.

## Try the native shadow desktop

Run `tools/shadow.sh` on Apple Silicon with macOS 26, Swift 6.3.3 and the macOS 26.5 SDK. Start with **Shadow → Try a fixture**, check **Editor** and **Terminal**, then **Split right**. For an owner-only read using existing permissions choose **Shadow → Read my windows**. The app cannot apply a proposal. In **Simulator** try revocation and fresh work on synthetic windows.

Follow the [review guide](docs/phases/Shadow/README.md) for the walkthrough, evidence and manual checks. `tools/verify-shadow.sh` runs the headless suite including the offline checks. The shadow app never takes control of your windows.

## Run the offline desktop

On Apple Silicon with macOS 26, Apple Swift 6.3.3 and the macOS 26.5 SDK, run `tools/preview.sh` from the checkout. One normal window contains both simulated displays. Select **Revocation** and press **Play**. Watch the owner editor as the agent works, loses its grant and disconnects. Choose **Success** for a verified run or **Workspace** to edit the desktop yourself. Quit to discard all simulated state.

[![Two simulated displays with concurrent owner and agent activity](docs/phases/Offline/renders/agent.png)](docs/phases/Offline/README.md)

Run `tools/verify-offline.sh` for the headless checks. This never opens the preview. See [the review guide](docs/phases/Offline/README.md) for controls, prerequisites, rendered examples, [measurements](docs/phases/Offline/performance.md) and [qualification limits](docs/phases/Offline/qualification.md).

## Current scope

[Integrated offline authorization](docs/deltas/HAL-DELTA-0004.md) · [Passive R1 review](docs/phases/R1-review/README.md)

[Owner decision D24](docs/deltas/HAL-DELTA-0003.md) selects Halcyon's own native Swift window manager. [D32](docs/deltas/HAL-DELTA-0011.md) extends the [D31](docs/deltas/HAL-DELTA-0010.md) trials to native login. [D35](docs/deltas/HAL-DELTA-0014.md) retires AeroSpace at cutover. It remains a historical reference and one-time import source. The fork, vendoring and derivative options are closed. The [R7 planner](docs/phases/Offline/planner.md) runs on fixtures with AeroSpace absent. D25 authorizes offline R2, R5/R6, R7 and R8 integration. The [login bar](docs/deltas/HAL-DELTA-0007.md), [local RAM controls](docs/deltas/HAL-DELTA-0008.md) and [appearance](docs/deltas/HAL-DELTA-0009.md) are explicit extensions. The observer and remote clients have no process controls.

P0 discovery was accepted as a basis at `97f47e4eea46ea464454a1b06d1cbeb2267f2162`. The owner accepted G0.T, D23 and [HAL-ADR-0001](docs/decisions/HAL-ADR-0001.md) at `867219ae02eb2870ac1f65c76fb5cb45ab0dad0c`. The [dated decision](docs/phases/R1/01-phase-specification.md) supersedes pending language in the immutable review package and authorizes R1a–R1d. The later installed WM decisions govern the current desktop. The R1 observer remains passive.

## Use the observer

**Historical R1 tool.** The native bar and WM do not require this separate tool. On a migrated desktop use `tools/apps.sh status` for current health. Legacy publisher data may be absent. Never restart the old manager to populate this observer.

On an Apple Silicon Mac running macOS 26 with Swift 6.3.3 and the macOS 26.5 SDK, build in Terminal. Use the same executable from the current local graphical login. No installation or configuration change is required.

```sh
tools/build.sh
.build/release/halcyon capabilities
.build/release/halcyon status
.build/release/halcyon snapshot --bank 1 --json
.build/release/halcyon observe
```

`observe` stays in the foreground. In another terminal in this checkout run any of these commands. Ctrl-C in the first terminal stops collection. A standalone read uses a temporary reader when the owner is absent. No unattended service starts.

```sh
.build/release/halcyon health
.build/release/halcyon explain --json
.build/release/halcyon watch --json --limit 4 --seconds 10
printf '%s\n' '["status"]' '["snapshot","--bank","2"]' | .build/release/halcyon batch --json
```

**Passive reads only.** The supported AeroSpace 0.22.1-Beta CLI must match the pinned Homebrew build. This separate program inspects the original watcher's optional publications, display state and provider hints. Window membership is incomplete by design. Missing data stays unknown. `--fresh` requests another passive check. A report may be stale, partial or unavailable. After loss of a reported count, `?` means unknown. A standalone read invalidated in flight returns `invalidated` without publishing the torn view. Shared clients can still read aged evidence while `health.retiring` indicates worker cleanup. Check field quality before using a result. No observer command accepts desktop effects. See the [owner's decision](docs/phases/R1/04-delta-register.md) before running any historical code.

| Start here | Purpose |
| --- | --- |
| [Correction results](docs/phases/R1-review/qualification.md) · [Suite migration](docs/phases/R1-review/suite.md) | Current regression evidence, performance limits and ownership transfers |
| [Delegation](docs/phases/R1-review/delegation.md) · [Shadow planner](docs/phases/R1-review/native-wm.md) · [Native execution](docs/phases/R1-review/executor.md) | Historical design inputs for R2, R7 and R8 |
| [R1 usage and design](docs/phases/R1/03-implementation-report.md) · [Read contracts](docs/phases/R1/02-contract-bundle.md) | Original R1 lifetimes, behavior and boundaries, subject to the corrective review above |
| [R1 evidence](docs/phases/R1/05-verification-evidence.md) · [Gate](docs/phases/R1/06-gate-decision.md) | Historical R1 archive, measured limits and prior recommendations |
| [Concurrent graphical probes](docs/phases/R1/graphics.md) · [Profiling](docs/phases/R1/profiling.md) | Safe fixture results, live proposal and tool requirements |
| [Master specification](SPEC.md) · [Disposition](docs/phases/G0.T/disposition.md) | Accepted basis, as amended by D23, R1-D01, D24 and D25 |
| [Technology decision](docs/decisions/HAL-ADR-0001.md) · [Measured results](docs/phases/G0.T/performance.md) | Selection, counterargument and comparative data |
| [Runtime and proposed tree](docs/phases/G0.T/architecture.md) · [Roadmap](docs/phases/G0.T/roadmap.md) | Earlier design and gates, subject to the current review package |
| [Sovereignty](docs/phases/G0.T/sovereignty.md) · [Graphics](docs/phases/G0.T/graphics.md) · [Remote](docs/phases/G0.T/remote.md) | Mature ownership, concurrent use, trust and feasibility limits |
| [P0 discovery](docs/discovery/README.md) · [AeroSpace stabilization](docs/runbooks/aerospace.md) | Original behavioral evidence and historical recovery |
| [Original specification](SPEC-0.1.0.md) · [P0.0 review bundle](docs/phases/P0.0/02-contract-bundle.md) | Historical draft inputs and original hash inventory |
| [Phase register](docs/phases/README.md) · [Delta register](docs/deltas/README.md) | Current and superseded scope |
| [Contracts](contracts/README.md) · [Glossary](docs/ontology/glossary.md) | Original invariants, definitions and examples |
| [Contributing](CONTRIBUTING.md) · [Agent instructions](AGENTS.md) | Review and development workflow |

## Check R1 offline

```sh
tools/verify.sh
```

The offline suite builds debug and release, checks replay against an independent oracle, verifies wait and admission bounds and audits the read profile. See [corrective qualification](docs/phases/R1-review/qualification.md) for the separate clean-checkout, sanitizer, isolated worker and strict archive commands. The historical archive has known numerical misses. Keep live tests gated.

## Check the historical bundles

The original draft and later review packets remain available for reproducible verification. Their recorded authorization statements belong to those revisions.

### Check the draft

Use Python 3.11+ from the root. Only environment preparation requires package access. With dependencies already available, run just the last three commands.

```sh
python3 -m venv .venv
.venv/bin/python -m pip install -r docs/phases/P0.0/requirements.txt
.venv/bin/python -B docs/phases/P0.0/verify_bundle.py
.venv/bin/python -B docs/discovery/verify.py
.venv/bin/python -B docs/phases/G0.T/verify.py
```

The checks consume archived inputs, synthetic examples and recorded aggregates offline. They require no desktop permissions and grant no approval. **Do not run the historical P0 or G0.T live probes on the active desktop.** Earlier vendor commands can trigger layout and focus changes.
