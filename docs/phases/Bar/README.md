# The native Halcyon bar

**Click the clock** on either display. The panel says **Halcyon**, shows the number of displays and available readings, and offers **Restore SketchyBar**. Closing the panel leaves the bar running. Nothing starts automatically at the next login.

These are examples rendered by the same Swift painter with made-up data. The blank middle of the built-in bar clears the camera.

![Built-in, first ten workspaces](built-in.png)
![External, second ten workspaces](external.png)

## Use it

Run from the checkout in the local graphical login. This trial requires the qualified [SketchyBar installation](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/integrations/sketchybar/Launch.swift), matching callbacks and helpers, a recent workspace report, Apple Silicon, macOS 26, Swift 6.3.3 and SDK 26.5.

| Command | Result |
| --- | --- |
| `tools/bar.sh start` | Hand the visible bar to Halcyon until stop, failure or logout |
| `tools/bar.sh start 5` | Return it automatically after five minutes. Accepts 1–1440 minutes |
| `tools/bar.sh status` | Check both panels, readings and workspace data |
| `tools/bar.sh status --json` | Inspect aggregate timing, resource and continuity counters |
| `tools/bar.sh stop` | Retire the panels, restore the previous bar and verify the handback |
| `tools/verify-bar.sh` | Run offline checks without opening panels or touching SketchyBar |

**Recovery** · If the clock is unavailable, use `~/projects/halcyon/tools/bar.sh stop`. Repeat after a failed handback when the original application is reachable again. A stopped or replaced vendor binary may prevent verification. No command restarts a vendor, reinstalls deleted items or changes the login configuration. If a D26 trial is running, the switch returns those five callbacks to their original owners first. Stopping restores the original bar without resuming that trial. The original readings can take their usual interval to refresh.

## What the controls do

| Area | Behavior |
| --- | --- |
| CPU, RAM, GPU, disk | Sample interval CPU load, the original memory pressure convention, driver utilization, remaining decimal GB and startup container usage. [Meter definitions](../Meters/README.md) |
| Volume | Click to mute, scroll in two-point steps or right-click for Sound. A replacement or fixed output can refuse the change |
| Network and padlock | Physical link type, without SSID. Green requires a running Tailscale backend and an online selected exit. Click the lock to open Tailscale. No egress test |
| Workspace numbers | Blue denotes focus, lavender visibility and a darker pill reported occupancy. A dot marks uncertainty. Click a current number to use the existing workspace helper. One screen follows the visible bank |
| Sun or moon | Sleep disabled or normal policy. Click for the existing sleep toggle, which may request normal macOS authorization |
| Battery and clock | Power source, charge and time. Click the clock for status and rollback |

Only local gestures enter [these routes](../../../apps/bar/Actions.swift). Holding a button through a bank, target or display change cancels that press. There is no agent endpoint, global input monitor or CLI for desktop actions. A control response is separate from the next independent reading.

## How it works

- [Panels](../../../apps/bar/Panels.swift) prepares a nonactivating 34-point AppKit panel per screen. [The view](../../../apps/bar/Surface.swift) and [painter](../../../packages/bar/Painter.swift) share layout, hit testing and invalidation. [One small bitmap](../../../packages/bar/Backing.swift) per display provides an immutable image for the layer. Confirmation requires an actual draw, layer contents at native scale, the panel's own on-screen WindowServer record, matching geometry and no key or main window. This does not measure obscuration or photon time.
- [One feed](../../../apps/bar/Feed.swift) serves all screens. Hardware reads run off the main actor with one pending refresh per source. Local audio, power, network and workspace notifications supplement bounded refreshes. Rendering batches results for 7 ms. No per-widget shell timers. The exit indication uses one bounded Tailscale status process approximately every 15 seconds.
- [Workspace banks](../../../packages/bar/Workspaces.swift) read the same [passive publications](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/integrations/publication/Publication.swift) as R1. Halcyon issues no WM queries. Six-second expiry, conflicting rows or missing assignments disarm navigation. Counts age separately. They cannot prove window membership. Screen changes invalidate gestures and earlier reports. Unsupported topology can end the trial.
- [The supervisor](../../../integrations/bar-session/Supervisor.swift) waits for readiness before [hiding the predecessor](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/integrations/sketchybar/Presentation.swift). A private inherited socket pairs it with its renderer. A missed heartbeat for nine awake seconds, a broken channel or a failed frame causes recovery. A private temporary record gates a single owner and scopes stop requests. The panel also tries recovery if the supervisor exits. Simultaneous loss of both processes requires the explicit stop command.
- **SketchyBar is still needed.** Its hidden two-second workspace controller supplies the reports used elsewhere in the desktop. Its existing sleep callback keeps its five-second cadence via `updates=on` while hidden. Returning the screen resets that policy to `when_shown` on the unchanged callback. See the predecessor's [item visibility](https://github.com/FelixKratz/SketchyBar/blob/v2.24.0/src/bar.c#L153-L170) and [callback scheduling](https://github.com/FelixKratz/SketchyBar/blob/v2.24.0/src/bar_item.c#L112-L137). Before removing SketchyBar, replace both functions and verify their other consumers, including on wake and display changes. AeroSpace remains the sole window manager.

[Owner scope](../../../deltas/HAL-DELTA-0006.md) · [Verification](qualification.md)
