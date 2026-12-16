# Halcyon at login

**Click the clock to check the window manager or choose a theme.** The panel follows the current source for that display. **Halcyon WM** means a fresh native page, **AeroSpace** means an available compatibility page, and **WM unavailable** means the source is uncertain or the page has expired. Counts can expire independently. Opening the panel adds no new polling.

Poimandres Storm is the default. Choose Catppuccin Mocha for the previous look. Both 34-point bars change together. A choice from the clock panel becomes your preference for future launches. The offline and shadow windows read it when they open or regain keyboard focus. Terminal, editor, wallpaper and macOS preferences stay as they are.

![Built-in display with camera clearance and slots 1–10](built-in.png)
![External display with slots 11–20](external.png)

The examples on this page use invented data rendered offscreen. The [Swift palette](../../../packages/appearance/DesktopTheme.swift) uses colors from [Poimandres Storm](https://github.com/drcmda/poimandres-theme/blob/main/themes/poimandres-color-theme-storm.json) and [Catppuccin Mocha](https://catppuccin.com/palette/). The bar keeps its translucent background. The panels use opaque surfaces. The only Halcyon appearance preference is `theme` in `io.halcyon.appearance`. An absent or unrecognized choice falls back to Storm.

<img src="themes.png" width="354" alt="Clock panel with two palettes, Storm selected, and a separate stop button">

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
| Clock | Check readings, choose a theme or **Stop until next login**. The close button dismisses the panel. |

## Operate the login bar

Run from the Halcyon checkout as the logged-in owner. The qualified setup uses Apple Silicon, macOS 26, Swift 6.3.3, SDK 26.5, the shared desktop hooks and, in AeroSpace mode, the [original watcher hooks](https://github.com/nkuhanas/arch-hyprland-dotfiles/commit/0eefb987ea13afcd8bc42a54ccf4b42e6569e362). The dotfiles installer leaves activation to Halcyon.

| Command | Effect |
| --- | --- |
| `tools/bar-login.sh status` | Verify registration, signed executable, and release hash |
| `tools/bar.sh status --json` | Check panels, readings, timing, theme and maintenance counters |
| `tools/bar.sh stop` or `tools/bar.sh start` | Stop for this login or resume the installed release |
| `tools/bar-login.sh prepare` | Build and stage a private versioned release and check current evidence and controls without switching |
| `tools/bar-login.sh enable` | Explicitly install or upgrade the login bar. Check the new panels and try to restore the prior native registration on failure. |

The [installer](../../../tools/bar_login.py) manages only Halcyon releases. An unsuccessful update can reinstate the previous native release. The owner retired the SketchyBar recovery command, saved login item, digest and standalone recovery script on 2026-12-15 Pacific. A conflicting bar blocks installation.

## What replaced the hidden bar

- **Startup and drawing.** A per-user Aqua LaunchAgent starts the [supervisor](../../../integrations/bar-session/Supervisor.swift). It uses an inherited connection to one [AppKit renderer](../../../apps/bar/Panels.swift). A single session lease prevents duplicate owners. A failed process can restart under launchd. A deliberate stop exits successfully. Neither a normal build nor the observer installs a service.
- **Native workspaces.** Under [D32](../../deltas/HAL-DELTA-0011.md), [the writer](../../../apps/wm-session/RailServer.swift) publishes verified occupancy, visibility and selection directly to this rail. Its private socket and peer checks bind releases to the current display, session and page. Missing or stale pages disarm clicks. A single display shows only the selected ten-slot bank and swaps it when a chord crosses banks. The bar neither overlays a second row nor calls an AeroSpace helper during native ownership.
- **AeroSpace compatibility.** The companion filter extends the existing watcher's one response with [numeric metadata and visibility](https://github.com/nikitabobko/AeroSpace/blob/381b3e2b6436024636138a3df11d2922860b1830/Sources/AppBundle/command/format.swift#L137-L180). It returns the original three columns and status to that watcher. There is no extra WM request. A private atomic file carries slot, display ordinal, visibility, focus and optional native identity. An independent focus hint can describe an empty slot. [Projection](../../../integrations/publication/Watcher.swift) cross-checks native window numbers and owner PIDs. Empty-slot destinations use configured policy. When both banks share one display, the last page can survive a missing focus hint without claiming focus. Conflicts and old topology disarm navigation. The bar expires reports after 21 seconds to accommodate the watcher's 15-second reconciliation. Re-reading cannot renew evidence. R1 keeps its own shorter freshness limit and `completeMembership=false`. This publication applies only while AeroSpace is the writer.
- **Power.** A [shared feed](../../../apps/bar/Feed.swift) coalesces slow reads off the main actor. The login bar [checks](../../../integrations/bar/Awake.swift) the existing sleep policy roughly every five seconds and on relevant events. It verifies both assertion types against the current process lifetime. A bounded label lookup runs at startup, on loss or change, and periodically at one minute. Confirmed policy mismatches can use the existing locked `sleep-mode.sh sync` path, with at least 15 seconds between attempts and separate readback. Unknown jobs and ambiguous assertions remain unconfirmed. Automatic maintenance never changes the sleep setting.
- **Dependencies.** The [graph check](../../../tests/verify_bar.py) excludes the old SketchyBar adapter, planner, agent executor, capture and global input. The older five-meter trial remains a separate historical target. The bar uses a compatibility-only workspace helper, the local sleep helper, native macOS sensors and an occasional bounded Tailscale status query.

## Evidence and limits · 2026-12-15

Run `tools/verify-bar.sh` for offline checks. Run `tools/verify-shadow.sh` for replay, presentation, passive CLI separation and the historical suites. To inspect all four new synthetic preview images after building, run `.build/release/halcyon-preview --render-themes .build/themes`. Historical render commands keep the original evidence palette.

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
