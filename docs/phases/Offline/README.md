# Halcyon · Offline desktop review

**Review candidate · 2026-12-15.** [D25](../../deltas/HAL-DELTA-0004.md) governs this work. The preview executes Swift plans against an in-memory desktop and verifies the result. Every window, reading, command, task and input inside it is simulated. The active desktop and its existing writer remain independent. Acceptance and live operation are separate decisions.

## Run it

Use the repository root on an Apple Silicon Mac with macOS 26, Apple Swift 6.3.3, SwiftPM and SDK 26.5. Command Line Tools suffice. [Build checks](../../../tools/build.sh) require the pinned compiler and SDK. No extension, login registration, additional display or permission prompt is needed.

**Open the preview manually** in one resizable AppKit window, minimum content size 1040 × 660 points. Close the window or press ⌘Q to discard the session.

```sh
tools/preview.sh
```

**Verify headlessly** with Python 3.11+ and Git. The [script](../../../tools/verify-offline.sh) builds both configurations, checks isolated R1 regressions, replay, rendering, the measurement archive and both sanitizers. The two strict R1 performance verifiers run separately and report their known numerical misses. They remain open. For the optional legacy P0 schema checks use an existing `.venv/bin/python` with the [archived requirements](../P0.0/requirements.txt) or set `HALCYON_HISTORY_PY` to its absolute path. The script reports a skip if neither exists. The new checks require no downloads. [Fresh benchmarks](performance.md) are separate from correctness verification.

```sh
tools/verify-offline.sh
```

## Two-minute demo

1. Open the **Workspace** menu and select **Revocation**. Press **Play** or Space. The editor on laptop slot 9 receives a simulated input every tick. The agent owns only `agent.Q` on the external display. Its private widget advances while the owner keeps working.
2. Pause before tick 26 or reset and step with →. At 23, inspect **Tree** on the right and click **Foreground denied**. Open **All receipts** to compare an issued edit with a queued resize. At 26 the agent loses its grant and widget. The resize is cancelled. The edit has no confirming observation, so its receipt stays unknown.
3. Continue to 28, 40 and 54. The old callback fails, the secondary disappears and display number 2 returns as generation 3 without its grant. At 61 fresh model evidence clears quarantine. At 120 the editor has received 120 inputs. **Replay** starts a new run. **Reset** returns to its paused seed.
4. Select **Success** and play through tick 22 to see three verified operations, then the release at 90. In **App workflows** inspect the exact Yazi tab, delayed Ghostty window and continuing tmux task. In **Recovery** compare a dashed partial frame at 5 with the restored frame at 15, then watch occupancy become unknown at 30 and recover at 38. Open the telemetry group at 45 to see the device changes.
5. Return to **Workspace** for manual editing. Pick an empty slot, add a window and split it. Try resize, solo, float, fullscreen, close, send, bank switching, detach and attach. Select the laptop before choosing **Allocate**. **Inspect** exposes scoped requests and **Revoke** fences the grant. Use **Commands** for the whole registry, including simulated physical chords. [Controls and keyboard guide](preview.md).

## Rendered examples

![Owner editing next to the agent's three-window workspace at tick 23](renders/agent.png)

All images are private bitmap renders from the shared drawing code. Recreate them with `.build/release/halcyon-preview --render .build/preview` after a release build. They contain no desktop capture. The compact variant is 1040 × 660 pixels. The other examples are 1296 × 784.

| Review path | Frames |
| --- | --- |
| Authoring | [Initial banks](renders/workspace.png) · [Palette](renders/palette.png) · [Compact](renders/compact.png) |
| Concurrent work | [Held requests](renders/agent.png) · [Tree and geometry](renders/tree.png) · [Revoked](renders/revoked.png) · [Detached](renders/detached.png) · [Reconnected](renders/reconnected.png) |
| Successful work | [Verified layout and model](renders/verified.png) · [Release and final owner state](renders/success.png) |
| Applications | [Yazi hover and selection](renders/workflow.png) · [Terminal removed, task running](renders/terminal.png) |
| Faults | [Partial readback](renders/partial.png) · [Missing source sequence](renders/gap.png) · [Fenced grant awaiting cleanup](renders/fenced.png) |
| Telemetry | [Unknown GPU](renders/providers.png) · [Changed devices and stale disk sample](renders/conditions.png) |

## Implementation and evidence

| Component | Boundary |
| --- | --- |
| [WindowPlanner](planner.md) | Pure Swift over DesktopCore. Validates complete evidence, transitions the workspace trees and proposes only the changed placements. Includes a separately buildable JSON oracle |
| [Delegation](delegation.md) | Authenticates test identities in memory, scopes grants, filters data and controls each final dispatch and terminal receipt |
| [PlatformSimulator](simulator.md) | Keeps an independent device image and confirmed ledger. Injects lag, disagreement, crash and writer loss. Verifies a scoped plan before commit |
| [OfflineDesktop](../../../packages/offline/Desktop.swift) | A single `DesktopSession` serializes owner requests, scripted turns, grants, bounded fixture providers, application lifetimes, planning and readback |
| [DesktopPreview](https://github.com/nkuhanas/halcyon/blob/4f8672ff214d04c7cd28e7c3c494ec5120d72dad/apps/preview/Window.swift) | AppKit, Core Animation backing and Core Graphics drawing. The same controls, projection and renderer run against a software bitmap without opening a window |
| [DesktopChecks](../../../tests/offline/Check.swift) | Exercises the shared session, compares each tick with an owner-only control and checks exact effects, replay and failures |

The [manifest](../../../Package.swift) keeps all of these outside `halcyon` and the passive R1 runtime. [Qualification](qualification.md) records the actual checks, historical exceptions and proposed next trial. [Performance](performance.md) separates planning, independent execution, broker pressure and whole-preview costs.
