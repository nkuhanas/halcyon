# Power, Clipboard and System

[Scope and changes](../../../deltas/HAL-DELTA-0031.md) · [Private profile](../../../profiles/README.md#system) · [Measurements](../../performance/services/README.md)

Click the clock, then **Halcyon Settings…**. The new pages use the current desktop palette. Closing Settings leaves the bar and Input in charge. None of these pages installs a login item.

[Power](power.png) · [Timer panel](timer.png) · [Clipboard](clipboard.png) · [System](system.png)

These offscreen renders use fixture data. In particular the example clipboard is populated, while the installed default is off.

## Power · ⌘7

| What you need | Control | What survives |
| --- | --- | --- |
| Let the display go dark during a long job | Choose an interval, then **Mac only** | The current bar process, up to the chosen limit |
| Keep the display visible as well | **Mac + display** | Same limit |
| A quick hour | Right-click the sun or moon on either rail | The same timer on both rails |
| End a temporary hold | **End timer** in either panel | The global sleep setting stays unchanged |
| Change the persistent policy | Left-click the sun or moon, **Caps+I** or use the global control in Power | A system-wide setting that can survive reboot |

Timers are available when normal sleep is on. A temporary hold prevents idle sleep. It grants no right to override closing the lid, choosing Sleep, a depleted battery or thermal protection. Use normal sleep before putting the Mac away. **Until stopped** still ends with the bar. A closed lid reading reports the sensor, without predicting clamshell behavior. Adapter watts describe reported capacity, not consumption.

The [feed](../../../apps/bar/Feed.swift) watches the power source and coalesces battery samples every 30 seconds, regardless of display count. The [policy](../../../integrations/machine/Power.swift) checks the global setting, lid and its own assertions every five seconds. A Mac timer holds the user-idle system assertion. A display timer or enabled persistent policy holds both system and display. The process records each returned ID, checks its name, type and level, and treats unavailable readback differently from a lost or recycled ID. Failed creation backs off for at least 15 seconds. Timed assertions have a kernel timeout plus a local expiry. Release is limited to verified IDs. No guest job or similarly named process is stopped.

An explicit global request compares the previous reading with a fresh one. Only the two fixed `pmset -a disablesleep` values run through macOS authorization. Halcyon never reads an administrator password. It rereads the actual policy after the command. Denial, timeout and conflicting state never trigger a replay. A power poll cannot enter this path. See Apple's [IOKit assertion API](https://developer.apple.com/documentation/iokit/1557134-iopmassertioncreatewithname).

### Laptop screen

The `toggleLaptopScreen` key action turns the built-in screen off, and on again. While it is off, macOS has no such display and draws nothing for it, so opening the lid for Touch ID leaves the workspaces alone. The windows are laid out again once when it goes off and once when it comes back.

- It needs another display. Six seconds after the last one is gone, the built-in screen comes back.
- Pressed with the lid closed, it turns the screen off as soon as the lid opens. If macOS turns the screen on again, [Input](../../../apps/keyboard-session/BuiltInDisplay.swift) turns it off, at most three times in 30 seconds.
- It uses one [private macOS call](../../../deltas/2026-12-29T03-00-00Z-laptop-screen.md), because no public call can do this. The change is made for the life of the Input app, so macOS should undo it when Input quits, crashes or is updated. Turning the keyboard map off undoes it as well.
- `tools/apps.sh keyboard status` says what the last press did.

## Clipboard · ⌘8

1. **History starts off.** Native Yazi copy works independently. Choose **Enable** to remember new text and local file URLs in the Input process. macOS may ask for paste access. If access is restricted, review **Privacy & Security → Paste from Other Apps** for Halcyon Input and choose **Try again**. The collector requires continuing permission.
2. **Copy** restores a recent entry locally. Paste it yourself. The remove button forgets one item. **Clear history** leaves the system clipboard alone. It ignores any pending read and skips the clipboard generation present at the clear, so the next poll cannot put that item back.
3. **Turn off** clears history and stops the timer. Lock, sleep and user switching clear the list. A permitted collector can resume after return without importing the previous clipboard. Quitting Input or changing desktop profiles resets consent in Halcyon, even if the collector was paused when the profile changed. Closing Settings hides previews and drops its copy.

The [single collector](../../../integrations/clipboard/ClipboardOwner.swift) checks change counts every 600 ms only while enabled. Rapid intervening copies can be missed. It keeps at most 24 entries for 15 minutes, 32 KiB per payload and 256 KiB of payloads total. Swift object overhead and bounded previews are additional. It skips [concealed, transient and generated types](https://nspasteboard.org/), several manager-specific markers, known password-manager foreground apps, remote indicators and secure input. **An unmarked secret can still be remembered.** History has no database, search index, remote surface or activity payload. This is ordinary process memory, with no claim of secure erasure. Clipboard and accessibility calls to external providers can stall independently of the event tap.

### File copy and browser paste

Use the macOS Yazi binding from the companion checkout. The [Yazi keymap](https://yazi-rs.github.io/docs/configuration/keymap/#shell) runs `yank` first. The escaped format `%%s` and `%y` expand to one NUL-terminated path per member of the saved group. The signed Input client reads the bounded stream on stdin. It accepts at most 128 absolute UTF-8 paths totaling 48 KiB. A separate native pasteboard item per URL and a newline-separated string preserve both native consumers and text applications. No active tab has to be closed.

After a successful file write, one eligible browser paste can consume a [two-minute ticket](../../../integrations/clipboard/Pasteboard.swift). The ticket is local to the current Input process and pasteboard generation. The keyboard policy keeps ordinary paste on the direct path. Given a fresh positive modal match, it transforms the original down/up pair into Go to Folder. The [picker](../../../integrations/clipboard/OpenPanel.swift) handles at most 32 regular files from one directory, bounds the list to 256 rows, and checks the app birth, panel, selection URLs, file identities and current clipboard. The event tap performs no AX reads. No coordinate clicks, synthetic events or filename guesses are used.

A missing preflight leaves ordinary paste available. After Go to Folder, an uncertain match can leave the dialog open. Finish manually. Never infer an upload from the picker closing. Browser-specific AX support, including the availability of row URLs, needs an owner test. A scratch test should use a non-submitting form, two harmless files and a same-name decoy in another directory. Repeat with ordinary text and a changed clipboard. Do not submit a form or transmit files as a test.

## System · ⌘9

See the physical link, local Tailscale report and startup apps. **Open** requests a missing app in the background. The **At login** switch persists per profile. Closing a managed app is intentional. Halcyon will not launch it again during that login unless you ask. **Restore VPN** asks for confirmation because routes may change and connections can be interrupted.

[System](../../../integrations/machine/Startup.swift) runs inside the verified login bar. At a new login an atomic, private marker keyed by boot and GUI login prevents duplicate launches after upgrades and crashes. A blocked marker prevents automatic actions. App resolution is restricted to installed application directories and the requested bundle ID. Launch options disallow activation, prompts and duplicate instances. The app itself may still choose to show a window. Receipt of a launch request is separate from observing a running app. An eight-second deadline prevents a late lookup from launching.

The [network adapter](../../../integrations/bar/Clients.swift) reads the installed [Tailscale CLI](https://tailscale.com/docs/reference/tailscale-cli). Normal samples omit peers. Startup can wait up to 30 readiness probes within a 65-second dispatch budget. Only a ready client receives one `up` request with the private exit and route booleans. A failed or uncertain reply is never automatically retried. Up to three independent local status reads check that the selected exit ID has an exact DNS match and is online. No peer list is saved. This does not independently verify public egress, DNS, LAN access or route enforcement. Halcyon never accepts credentials. An expired Tailscale login must be resolved in the original app.

## Installation and diagnosis

Use the [System profile instructions](../../../profiles/README.md#system) first. Update Settings, bar, Input and WM using the shared release tool. In this migration the WM loses its cold-start script. The bar gains the single startup policy owner. Keep any pre-existing display hold until native readback confirms the intended policy. A migration may retire only an independently identified predecessor job. Old profile hooks are ignored. No LaunchAgent is required for the new features.

```sh
tools/apps.sh status
tools/apps.sh system status
"$HOME/Applications/Halcyon Settings.app/Contents/MacOS/halcyon-settings" --check-services
tools/apps.sh keyboard status
tools/apps.sh log
```

The status commands do not read the clipboard. They expose aggregate health without preview data or app labels. Repair a stopped host through `tools/apps.sh repair bar` or `tools/apps.sh repair input` after checking its status. A missing bar means no automatic login request or temporary hold. A missing Input host means no system file copy through this binding. Yazi retains its internal yank. Loss of a reply leaves an effect uncertain. Inspect before repeating it.

The [local protocol](../../../integrations/suite-link/Local.swift) uses one request per connection in a private GUI directory. Clients and hosts check the audit token, login, executable path, code identity and signer. Each connection has a new challenge and checks the active profile revision. Four concurrent requests per host, 128 KiB per frame and absolute deadlines limit work. An untrusted peer cannot request previews by sending an invalidation signal. A program with the user's privileges can still invoke the installed copy client or access the signing identity. These controls are local coordination within a trusted login, not a sandbox.

Run `tools/verify-services.sh` for the headless fixture, symbol checks, timings and sanitizers. It never touches the general clipboard or controls a real app. The separate `.build/release/halcyon-services-check --live-idle` check creates one two-second user-idle system assertion, verifies its type and checks automatic expiry. Run it only when intentionally testing a short hold.
