# Halcyon at login

**Click the clock to toggle the [focus outline](../SuiteUI/README.md#focus-outline), choose a theme or check the WM. Right-click it to open [Activity](../SuiteUI/README.md).** **Halcyon WM** means the rail has a fresh authenticated page. **WM unavailable** means the page is missing or stale. Workspace clicks stay disabled until the writer is confirmed. Opening the clock panel adds no new polling.

[Rooftops](../../design/rooftops/README.md) uses a flat rail. Poimandres Storm is the default. Pick Ivory for light panels or Catppuccin Mocha for the previous palette. The change updates both rails, the settings card, the RAM inspector, open decisions, the active WM outline, Capture surfaces and both preview apps. You can also use the **Theme** menu in `tools/preview.sh` or `tools/shadow.sh`. Selection, pending decisions and simulated state survive the change. The WM's empty workspace has no visible surface. Halcyon leaves the terminal, editor, wallpaper and macOS preferences alone.

![Built-in display with camera clearance and slots 1–10](../../design/rooftops/native/built-in.png)
![External display with slots 11–20](../../design/rooftops/native/external.png)

The examples on this page use invented data rendered offscreen. The [Swift palette](../../../packages/appearance/DesktopTheme.swift) uses colors from [Poimandres Storm](https://github.com/drcmda/poimandres-theme/blob/main/themes/poimandres-color-theme-storm.json) and [Catppuccin Mocha](https://catppuccin.com/palette/). Storm and Mocha use a translucent rail. Ivory uses an opaque rail. The panels use opaque surfaces. The [shared selector](../../../packages/appearance/ThemeSelection.swift) stores the active override as `theme.<profile-id>.<base-palette>` in `io.halcyon.appearance`. Switching profiles preserves independent choices. A missing or invalid value uses the [profile](../../../profiles/README.md) base. A notification only asks each app to reread its own preference. No other app can supply a color or action through the notification.

The **Focus outline** switch uses a separate `focusOutline.<profile-id>` key in the same preference domain. It defaults to on across palettes. Changing it leaves theme and layout intact.

<img src="../../design/rooftops/native/appearance.png" width="400" alt="Clock panel with Activity, Focus outline, three palettes, Storm selected, and a separate stop button">

## Find a memory user

1. **Click RAM.** Scroll through the readable processes in descending order of physical footprint. Each row has its own PID. The small bars compare rows to the largest process. Equal footprints sort by PID. The RAM pill itself still uses [memory pressure](../Meters/README.md). The sum of the rows measures something different.
2. **Pause** holds the ranking steady. Otherwise the panel samples every two seconds while visible. A lock marks a read-only row. The count of unavailable processes includes access failures and races with exit.
3. Choose **End…** to freeze the target. Check its name, PID and size. **Quit** asks a normal app to quit. **Stop** sends a termination request to another eligible process. **Force Quit** ends it immediately and can discard unsaved work. There is no automatic escalation. **Cancel** or close the panel to abandon the decision.
4. The footer reports the request and checks for exit. A missing row by itself proves nothing. If identity or access changed, select a current row again. A confirmation expires after 30 seconds. Dismiss the panel with the close button or the same RAM pill. It also closes after three minutes of inactivity.

<img src="memory.png" width="364" alt="Process ranking with memory, PID, End buttons and protected rows"> <img src="confirm.png" width="364" alt="Frozen selection with Cancel, Quit and Force Quit">

[Sampling](../../../integrations/bar-memory/Footprints.swift) is bounded to 16,384 PIDs. [Confirmation](../../../integrations/bar-memory/Termination.swift) checks the process lifetime, user, access and protection rules at selection and at submission. App quits use the selected NSRunningApplication. Signals use a [Darwin audit token](https://github.com/apple-oss-distributions/xnu/blob/main/libsyscall/wrappers/libproc/libproc.c) with no numeric PID fallback. No privilege prompt or process-control CLI. The closed card releases its row data and icons. Only an aggregate scan counter appears in bar status.

## Other controls

| Control | Owner action and evidence |
| --- | --- |
| Workspace | Click a current number to use the same destination as the chords. In Storm, cyan marks focus and mint marks a visible workspace on another display. Mocha uses blue and lavender. A muted pill indicates occupancy. A dot indicates uncertainty. |
| Volume | Click to mute, scroll in two-point steps, right-click for Sound. A changed or fixed output can refuse a request. |
| Network and padlock | Physical carrier and Tailscale exit status. Click the lock to open Tailscale. Green means the backend reports a selected online exit. Actual egress is untested. |
| Sun or moon | Existing sleep setting and owner toggle. Only an explicit toggle can request system authorization. The clock panel reports the separately verified display assertion. |
| Clock | Check readings, choose a theme, open Activity or **Stop until next login**. The close button dismisses the panel. |

## Operate the login bar

Run from the Halcyon checkout as the logged-in owner. The qualified setup uses Apple Silicon, macOS 26, Swift 6.3.3 and SDK 26.5. Enable integrations through the profile. The dotfiles installer leaves activation to Halcyon.

| Command | Effect |
| --- | --- |
| `tools/bar-login.sh status` | Verify registration, signed executable, and release hash |
| `tools/bar.sh status --json` | Check panels, readings, timing, theme and maintenance counters |
| `tools/bar.sh stop` or `tools/bar.sh start` | Stop for this login or resume the installed release |
| `tools/bar-login.sh prepare` | Build and stage a private versioned release and check current evidence and controls without switching |
| `tools/bar-login.sh enable` | Explicit initial native bar installation |
| `tools/apps.sh update bar` | Build, stage, sign and verify before changing the selected release |
| `tools/apps.sh repair bar` | Verify the installed release and start it if absent |
| `tools/apps.sh profile apply` | Select a validated snapshot for the running suite |

The [installer](../../../tools/bar_login.py) manages only Halcyon releases. A conflicting bar blocks installation. Late failures leave the selected release available for diagnosis and explicit repair. The owner retired the SketchyBar recovery command, saved login item, digest and standalone recovery script on 2026-12-15 Pacific.

## What replaced the hidden bar

- **Startup and drawing.** A per-user Aqua LaunchAgent starts the [supervisor](../../../integrations/bar-session/Supervisor.swift). It uses an inherited connection to one [AppKit renderer](../../../apps/bar/Panels.swift). A single session lease prevents duplicate owners. A failed process can restart under launchd. A deliberate stop exits successfully. Neither a normal build nor the observer installs a service.
- **Native workspaces.** [The writer](../../../apps/wm-session/RailServer.swift) publishes occupancy, visibility and selection. The private local connection checks both peers. Releases bind to a display, session and current page. On one display the selected bank changes when navigation crosses banks. As of [D35](../../deltas/HAL-DELTA-0014.md) the bar has no AeroSpace client, watcher, focus hint or second workspace source. The R1 passive observer remains a separate product.
- **Interrupted feeds.** The [rail link](../../../integrations/bar-session/NativeRail.swift) keeps its last numbers marked stale and disables clicks until a newly authenticated page matches the displays. It schedules at most one retry at a time with delays of 45, 95, 160, 210, 320 and 520 ms. After the burst it waits for ordinary meter updates. A new connection invalidates old retries. See [D50](../../deltas/HAL-DELTA-0029.md).
- **Power.** A [shared feed](../../../apps/bar/Feed.swift) coalesces slow reads off the main actor. The login bar [checks](../../../integrations/bar/Awake.swift) the existing sleep policy roughly every five seconds and on relevant events. It verifies both assertion types against the current process lifetime. A bounded label lookup runs at startup, on loss or change, and periodically at one minute. Confirmed policy mismatches can use the existing locked `sleep-mode.sh sync` path, with at least 15 seconds between attempts and separate readback. Unknown jobs and ambiguous assertions remain unconfirmed. Automatic maintenance never changes the sleep setting.
- **Dependencies.** The [graph check](../../../tests/verify_bar.py) excludes the old SketchyBar adapter, planner, agent executor, capture and global input. The older five-meter trial remains a separate historical target. The login bar uses native macOS sensors and the selected integration adapters. The owner's profile enables the local sleep helper and bounded Tailscale reads.

## Verification

[Cross-process theme checks](../../../tests/bar/Theme.swift) use private fixture preferences and exercise both directions, invalidation without a payload, and separate profiles. The renderer checks preserve selected rows, confirmation targets, a shadow split and active simulated work through a palette round trip. These checks leave real desktop preferences and user apps untouched.

Run `tools/verify-bar.sh` for offline checks. Run `tools/verify-shadow.sh` for replay, presentation, passive CLI separation and the historical suites. To inspect all six synthetic preview images after building, run `.build/release/halcyon-preview --render-themes .build/themes`. Historical render commands keep the original evidence palette.

## Historical evidence and limits · 2026-12-15

This table predates native WM ownership and profile-scoped appearance. Its original builds and numerical misses remain part of the archive.

| Scope | Result |
| --- | --- |
| Clean checkout | The combined bar and shadow suites passed on [the integrated source](https://github.com/nkuhanas/halcyon/commit/ce593127ca5204e5f0f36c2b2b393f20d5777a0e) including both sanitizers. [Extra bar checks](https://github.com/nkuhanas/halcyon/commit/4fc179f7ffb0b2e208a646a49d3a79185b11b931) passed on a second clean tree. The standalone frame profiler initially lacked the new palette and depended on preview test helpers. It now links the palette directly and the helpers stay in the preview. |
| Historical limits | Independent strict runs of `tests/evidence.py`, `docs/phases/R1-review/verify.py` and `docs/phases/Shadow/verify.py` with `--require-targets` each returned 2. The first two retain archived R1 admission and resource misses. The third retains a 1,000-window topology p95 miss. All three archives passed integrity checks. |
| Theme and layout | Separate launches with process-local preference overrides exercised both choices and the unknown-value fallback. 1,395 layouts in both themes, both workspace banks, camera clearance, hit testing, partial versus full updates, negative origins and narrow displays. Debug and release PNGs agree. Both Mocha strips match [D27](../Bar/README.md) byte for byte on this host. |
| Memory | [Checks](../../../tests/bar/Processes.swift) cover ranking, protection, stale identity, expiry, detached UI, and TERM and KILL of disposable children with reaping. The [table workload](../../../tests/bar/MemoryCost.swift) checks scrolling and release over ten panel lifetimes. No existing user app was ended for testing. |
| Recovery | [Eight login tests](../../../tests/bar_login.py) with temporary files and simulated launchd, including byte-identical restoration, upgrade failure and refusal of conflicting files. Ten isolated real child-process cases cover supervision, crash, stalls, focus and orphan handling. |
| Companion | All 16 watcher and sleep tests passed. The [companion guide](https://github.com/nkuhanas/arch-hyprland-dotfiles/blob/4d17e792083a1a7fb506299f4ac2889af964aa66/macos/README.md#halcyon-status-bar) covers the new controls. Four unrelated `test_resident_retry.py` errors also reproduce on the unchanged dotfiles baseline with a missing `aliases` key. |
| Live | On the 16 GiB M5, the prior service was unloaded and Halcyon registered. Both real panels reported matching geometry, two fresh banks, ten available readings and no focus ownership. Sleep stayed disabled with the pre-existing display assertion held. The backup matched the prior launch file. The original AeroSpace and display-awake processes remained in place. A separate passive `--fresh` check returned 20 configured slots on two displays with expired evidence marked stale and membership incomplete. See the [measurements by release](../../performance/README.md). |
| Unverified | A fresh login, actual recovery to the former service, display disconnection, sleep/wake, physical clicks, an app's save dialog and visible frame latency. Testing used private renders and status, without capturing the owner's desktop or injecting input. |

[Startup decision](../../deltas/HAL-DELTA-0007.md) · [Process controls](../../deltas/HAL-DELTA-0008.md) · [Appearance](../../deltas/HAL-DELTA-0009.md)
