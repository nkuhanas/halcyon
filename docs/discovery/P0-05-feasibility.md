# P0-05 · What the evidence supports

[Discovery index](README.md) · [Behavior](P0-01-behavior.md) · [Probe instructions](probes/README.md) · [Upstream pins](evidence/upstream.md)

**Keep 0.22.1-Beta under observation.** The upstream change addresses the recorded crash signature. Two independent problems remain even with a healthy WM. A late launch can override newer navigation, and a successful file-manager request can point at the wrong file. A useful Halcyon qualification must check outcomes and ownership of attention.

## Scope and environment

December 14, 2026 Pacific time, December 15 UTC. macOS 26.6.2 (25G83), arm64 Apple M5, 10 logical cores, 16 GiB. SDK 26.5, Swift 6.3.3, Python 3.15.2. DELL P2725DE external, monitor 1, second bank. Built-in Retina, monitor 2, first bank. Ordinals are observations, never identity. Dotfiles `9abd2be28bbf3d4cd13c1584ccbf20607945782a`. AeroSpace client and server 0.22.1-Beta `381b3e2`. Karabiner-Elements 17.0.0, SketchyBar 2.24.0, LinearMouse 0.13.0, Ghostty 1.4.0, Yazi and ya 26.8.15, Neovim 0.12.4, Firefox 162.0, Moonlight 6.1.0, Tailscale 1.104.7.

**Observed** means current aggregate readback or execution. **Isolated** means a fixture or synthetic target. **Prior** refers to the earlier, separately authorized intervention. **Source** is a reading at a pinned revision. **Inference** and **open** mark interpretations and unproven claims. The running system had normal background activity. No power cycle, app install, change to a shortcut, handler, preference or permission, live focus action, WM restart or third-party application write was part of P0. No raw reports, desktop inventories, paths to user files or screenshots are included.

## F01 · Crash attribution and recovery

- **Prior.** The [incident and recovery log](../runbooks/aerospace.md) records three 0.21.3-Beta IPS reports on December 9, 13 and 14. Same assertion path. The December 14 runtime message was `MacWindow is already unbound` at `TreeNode.swift:122` while handling a socket focus-by-ID request. No caller attribution. [Upstream 1311](https://github.com/nikitabobko/AeroSpace/issues/1311) describes this path with floating windows.
- **Source.** The [old focus loop](https://github.com/nikitabobko/AeroSpace/blob/d56e1637c3a1ed660d0cadd7534e94fb3218d1c3/Sources/AppBundle/command/impl/FocusCommand.swift#L125-L174) awaited centers while transforming the tree. The [new loop](https://github.com/nikitabobko/AeroSpace/blob/381b3e2b6436024636138a3df11d2922860b1830/Sources/AppBundle/command/impl/FocusCommand.swift#L130-L186) gathers centers first, checks membership against the current floating container and uses the virtual target rectangle before unbinding. Re-entry across an await is a plausible explanation. The exact offending interleaving was not captured.
- **Source.** [0.22.0-Beta](https://github.com/nikitabobko/AeroSpace/releases/tag/v0.22.0-Beta) explicitly names 1311, improves AX concurrency and changes `join-with` at container boundaries. [0.22.1-Beta](https://github.com/nikitabobko/AeroSpace/releases/tag/v0.22.1-Beta) addresses a [separate unplugged secondary crash](https://github.com/nikitabobko/AeroSpace/discussions/2448). Both matter to this configuration.
- **Prior.** Only the WM was upgraded. A normal restart required eight workspace corrections and one horizontal root layout correction. Ten tracked rows, focused window and visibility were restored at comparison. Three disposable windows split the right leaf (756 × 475 each) preserving the left (756 × 949). Twelve focus requests in four overlapping batches with a float completed under one server PID. Strict config and 38 targeted Python plus three Ruby checks passed. The broader 127-test run had four unrelated `test_resident_retry` errors for a missing `aliases` key. Do not report a green full suite.
- **Observed.** At 01:25 UTC the 0.22.1-Beta process had run for 1 h 6 min, the CLI and server builds matched and only the three prior local AeroSpace IPS reports were present. Strict dry run, monitor and Karabiner generation checks, transport validation and dead-window check passed. Normal restart cost is evidence against treating restart as recovery. Crash recovery, deeper nested joins and cold restoration remain unqualified.

**Inference.** An independent upgrade plausibly removes this specific crash. It cannot repair the launch race below. A single short run cannot establish a crash rate. Preserve the current build during discovery. For a proposed seven-day observation period, record active hours, start epochs, abnormal exits, stack fingerprints, relevant actions, display transitions and abandoned windows. Stop qualification on another matching report, unexpected restart, lost target or sustained unresponsiveness. Preserve local diagnostics, isolate the signature and use the [recovery plan](../runbooks/aerospace.md) only after review. A downgrade restores a known fault.

## F02 · Live status latency

**Observed.** [Rotated subprocess trials](probes/queries.py), [aggregate results](evidence/queries.json). Forty per path, all returned nonempty, 150 ms gaps, 3 s outer deadline. Monotonic wall time through child exit, including process creation and IPC. Median, nearest-rank p95 and max in ms.

| Read | Median | p95 | Max |
| --- | ---: | ---: | ---: |
| Direct focused workspace | 88.0 | 187.7 | 263.8 |
| Direct workspace/window ID pairs | 86.7 | 236.3 | 281.7 |
| Wrapper focused workspace | 99.6 | 192.2 | 269.5 |
| Wrapper workspace/window ID pairs | 105.7 | 200.6 | 1429.8 |

The single 1.43 s tail can outlive multiple user decisions. Client startup, scheduling, server work and load are confounded. These timings do not isolate wrapper overhead, guarantee a fresh snapshot or measure key-to-paint. The prior 20-sample run in the incident log had lower tails. An event-driven reader with a bounded, coalesced refresh and visible freshness is worth testing.

## F03 · Script behavior and launch race

**Isolated.** [Harness](probes/glue.py) and [counts, timings and last synthetic trace](evidence/glue.json). Twenty trials each. Bash ran the pinned intent and action scripts with a fake WM, fixed anchor 20, direction up, new leaf 30, synthetic rectangles, fake refresh/solo and disabled bar. The app command was `/usr/bin/true`. No hardware events, AX, actual application startup, true WM transaction costs or frame presentation. These are harness costs, including fake shell commands and built-in sleeps. Do not add them to F02 or multiply across cases.

| Fixture | Client calls per run | Median ms | p95 ms | Outcome |
| --- | ---: | ---: | ---: | --- |
| Workspace 8 | 1 | 37.9 | 43.2 | One eval for workspace and pointer |
| Move right | 7 | 23.4 | 32.1 | Includes focus recovery and mouse |
| Three-window insertion | 8 | 54.1 | 60.9 | Join down for the requested up split |
| New app, immediate discovery | 7 | 153.8 | 171.7 | Requests origin and focuses synthetic window |
| Delayed discovery, new user choice | 11 | 272.3 | 292.0 | Violates newest intent, 20 of 20 |

The race injection executes the real `focus-workspace.sh 9` inside launch discovery after the initial inventory. It settles intent 9. Two subsequent `workspace 3` calls and `focus --window-id 30` follow. Final intent says 9 and fake workspace says 3. This proves an achievable order in the script, **not its live incidence**. Require the new launch policy to retain a placement target while independently expiring permission to switch, warp and focus. Recheck after every suspension and before each effect. If a backend can only place by taking focus, return a blocked or partial result.

### Which rectangle controls insertion?

**Isolated.** [Twelve additional cases](evidence/splits.json) ran the [unaltered insertion script with synthetic geometry and a recording client](probes/splits.py). No explicit direction in these cases. The fake client kept frames constant after each command. A swap below is a requested correction, never proof of final geometry.

| Situation | Observed request | Decision exposed |
| --- | --- | --- |
| Two leaves, 1200 × 600 and 800 × 800. Compare x just before center to x at center | Horizontal in all four, swap left only before center | Square counts as wide, midpoint goes right |
| Two leaves, 600 × 960, y = 479 then 480 | Vertical in both, swap up only at 479 | Midpoint goes down |
| Three leaves, pointer (450, 200), saved leaf 20 at (0, 0) measuring 600 × 960. Current focus 20, then separate run with 30 current and 20 previous | Vertical and swap up in both. An unknown explicit 999 also falls back to up | Both focus callback orders can use the saved leaf |
| Same three leaves, same pointer, **explicit 20** | Horizontal and swap left | Lines 92–97 skip the saved rectangle. Live adjacent pair spans 1200 × 960. A launch repair can take this path |
| Inject join exit 7 twice | Both propagate 7, neither sets layout. Default requests focus on 30 anyway. Disabling new focus removes that request | Exit trap and placement success are independent |

**Proposal for D03.** Carry the intended anchor and its validated pre-arrival bounds together. A topology or membership change invalidates the plan. Decide whether to replan or decline, and check the focus grant independently. That preserves the pointer rule without relying on a callback race.

## F04 · CPU, memory and process churn

**Observed.** [Process sample](evidence/process-sample.json) over 120.06 s at 250 ms, 481 snapshots. [Quiet sample](evidence/quiet.json) over 300.08 s, 206 qualifying bins totaling 205.99 s. A bin requires 0.8–1.2 s elapsed, the same group members and at least ten preceding seconds without HID activity at bin start. [Process grouping](probes/sample.py) and [idle selection](probes/quiet.py). CPU is cumulative CPU time divided by wall time, as percent of **one** logical core. General CPU uses only processes seen in every sample. Memory is median instantaneous sum of RSS in MiB. Shared pages can count twice. No kernel or GPU attribution.

| Group | General CPU % | RSS | Quiet CPU % | Quiet RSS |
| --- | ---: | ---: | ---: | ---: |
| AeroSpace server | 11.39 | 83.2 | 10.39 | 81.1 |
| SketchyBar main | 0.97 | 22.9 | 0.91 | 21.8 |
| Karabiner group | 1.29 | 75.1 | 1.35 | 65.0 |
| LinearMouse | 0.17 | 77.9 | 0.05 | 72.2 |
| Ghostty group | 19.06 | 194.4 | — | — |
| Tailscale group | 4.37 | 113.4 | — | — |

There were 16 different lowercase `aerospace` client PIDs, one continuous. Ancestry to SketchyBar within eight hops identified **261 distinct other descendant PIDs** in two minutes, peak observed RSS sum 86.5 MiB. This is a lower bound on visible churn, including script pipelines. Polling misses short lifetimes and orphaned children. Zero continuous descendant CPU in the JSON means no continuously observed descendants. It says nothing about aggregate CPU of brief jobs. The sampler itself launches ps and the quiet pass invokes ioreg. Background software and this investigation remained active. No attribution to a specific module, no clean idle comparison, no claim about alternative WMs. A later test should instrument child launch counts per source, wakeups, CPU and peak physical footprint with and without one adapter at a time under matched workloads.

## F05 · Identity, permissions and native interaction

- **Observed.** In five sequential [read-only joins](probes/identity.swift), all 12 managed window-ID/PID pairs matched CG bounds each time. All 12 had `kCGWindowIsOnscreen`. Only five had `workspace-is-visible=true`. Thus seven would have given the wrong answer to a workspace visibility question. CG read and join took 40.0–52.0 ms. Existing AX trust allowed geometry reads in three existing Ghostty instances. Three windows returned three frames with one exact same-PID candidate each, zero list errors, 48.7–56.8 ms for the group. No AX writes, element text or titles. The snapshots are sequential. Identical frames in one process, tabs, stale IDs and PID reuse remain ambiguous. Do not promote geometry to identity.
- **Isolated.** [Virtual-key check](probes/keycodes.swift) mapped all 56 live main bindings to distinct SDK virtual-key/modifier pairs. The [generated table](evidence/reference.md) decodes 83 emitters. The SDK Events.h lines 281–301 give F13…F20 as hex 69, 6B, 71, 6A, 40, 4F, 50, 5A. [Rift](https://github.com/acsandmann/rift/blob/3be5dfd7915f9123fdd565e3205c9f8746e62305/src/sys/hotkey.rs#L1130-L1173) maps all eight to these values and [OmniWM](https://github.com/OmniNull/OmniWM/blob/ecc0cf6defba0c9b7140f6967ea82deefc6a2e9c/Sources/OmniWM/Core/Input/KeySymbolMapper.swift#L81-L88) uses their SDK constants. No registration, collision test against other apps, interception, held-modifier, secure-input or real keyboard trial. A simultaneous second receiver would contaminate this test.
- **Observed.** [AppKit probe](probes/local.swift) resolved a temporary ordinary folder and `public.folder` to Finder (nine type candidates), `public.directory` to Terminal (three). No explicit global `NSFileViewer` was found. Six of 81 configured associations differed in check mode, listed in [B04](P0-01-behavior.md). A private pasteboard round-tripped two synthetic file URLs in order, with spaces and punctuation.
- **Isolated.** The same probe created an unordered, nonactivating, mouse-ignoring NSPanel, activation policy prohibited. A synthetic checkbox changed 0 → 1 synchronously and remained 1 after 300 ms despite `accessibilityPerformPress()` returning false. The panel stayed invisible and non-key. This is an in-process accessibility method, **not** an external AX action, visible HUD trial or proof that a click would never activate the app. A no-prompt AX trust preflight was true for this execution context. A separately signed app must establish its own effective permissions.

### A real AX client and a synthetic target

**Isolated.** [Cross-process probe](probes/accessibility.swift), three runs with one child of each kind per run. Existing trust only. The child initializes AppKit, never orders its panel and deliberately exports its own control hierarchy for this test. The parent accepts no external target. It checks the child process, bounds AX calls at 250 ms and inspects two levels. In this setup the button container and the cell shared an identifier. The container reported `AXUnknown`. The cell reported `AXCheckBox` and exposed the value. Matching the identifier alone would be insufficient.

| Case | Result |
| --- | --- |
| One matching role and identifier, enabled, value 0, AXPress advertised | 3/3 AXPress returned success. Parent saw value 1 at 300 ms and child independently verified its state |
| Two matches with the same role and identifier | 3/3 declined to press. Children independently confirmed both values stayed off |
| Presentation | All six child checks passed for inactive app, invisible and non-key panel throughout sampled run-loop iterations |

An early disposable child asserted on the return from `setActivationPolicy(.prohibited)` and generated a local `ax` diagnostic. The policy was already prohibited. This Mac returned false when asked to set it again. The retained probe checks actual policy and exits cleanly on error. Calling `finishLaunching` and explicitly supplying accessible children mattered for this synthetic tree. No third-party control was pressed. These trials demonstrate one cooperative AppKit path, with no general claim about hidden controls, TCC inheritance, arbitrary apps or unobserved intervals.

### Capability preflight

**Observed.** Three fresh [platform probes](probes/platform.swift) agreed. Before initializing NSApplication, `NSScreen.screensHaveSeparateSpaces` returned false. After initialization it returned true. Discard pre-initialization values. The built-in display exposed 60 modes, 2× backing scale, 120 Hz nominal and a 32-point top safe inset. The external exposed 43 modes, 1×, 100 Hz and zero top inset. These are advertised modes and nominal rates, not measurements of presentation. The main output reported settable virtual-main and scalar volume and mute. IOPowerSources returned one source and the thermal state was readable. Capture, event listen and event post preflight all returned true in this context. No capture, event tap, key posting, permission prompt, audio write or display change. See the [API survey](platform.md) and [release evidence](release.md).

**Observed rail geometry.** Read-only `sketchybar --query` for the bar and items workspace.1, workspace.10, workspace.11, workspace.20, vpn, cpu, sleep and clock showed a height of 34. Active endpoints for 1–10 fell on bar display 1, 11–20 on bar display 2, the opposite of AeroSpace's monitor ordinals here. On the built-in screen the VPN item's right edge was at 572 and the first workspace began at 947. They cleared the notch in that sample. The [AppKit width estimate](probes/rail.swift) instead tests synthetic worst cases. With a 32-character Wi-Fi suffix the left group needed 883 of 665 available points. The secondary bank with full date and AC label needed 660 of 662 right points on the laptop. That single-screen case was simulated. See [all estimates and limits](shell.md).

## F06 · Real Yazi in isolation

[Probe](probes/yazi_dds.py), [aggregate results](evidence/yazi.json) and [integration study](yazi-first.md). The reported final batch includes three runs of each of seven modes. Single-tab counts are occurrence counts for printed observations. Two-tab counts are runs where each flag was true. `repeat` uses no command option. Two PTYs per run, synthetic paths and configuration, private socket verified before sending, known clients 881 and 882, chooser mode to avoid opening a real document. Subscriber reads typed event bodies including commas in filenames. PTYs must be drained. An initial undrained attempt stalled while requests returned success. That is a harness artifact.

| Trial on 26.8.15 | Result |
| --- | --- |
| Cold default reveal, existing file | 3/3 returned the requested second row |
| Default reveal of a missing file after directory load | 3/3 last hover **and chooser output** identified the absent file. It remained absent on disk |
| Cold `reveal --no-dummy` to second row, then chooser | 3/3 accepted but returned `1.txt` instead of `2 title, sample.txt` |
| Repeat reveal after directory load, check hover, invoke chooser | 3/3 correct with peer 881 at its own destination |
| Addressed cd, observe correct loaded directory, reveal, check hover, chooser | 3/3 correct with independent peer cwd |
| Probe receiver 882 after its exit while 881 keeps the bus open | All six final load-first and repeat trials returned zero at about 250 ms. A second probe 5.5 s later reported no receiver. One earlier load-first trial had already rejected at 250 ms. The lifetime varies. |

**Inactive tab trials.** Create a second active tab, retain the first tab's numeric ID, then explicitly address that first tab on peer 882. Observe 800 ms of events per command. All three `emit-to` and three `exec` trials agreed except where shown. No tab-switch event occurred during the warm and cold steps. The chooser was not used as proof of an inactive tab's contents.

| Test | Observed result | Implication |
| --- | --- | --- |
| Reveal a second item in the already-loaded directory | 6/6 reported hover on the intended inactive tab | Worth qualifying for warm, owned sessions |
| Change that tab to a cold directory and issue no-dummy reveal | 6/6 reported cd on target, loaded URL on the **other** tab and no target-tab load or matching hover in the interval | Reject cross-tab load and later silence as evidence of completion |
| Unknown numeric tab | No cd observed. `emit-to` accepted 3/3. `exec` reported unknown ID 3/3 | Use the reply where available. Bound the wait |
| Malformed tab string | Both interfaces accepted. 6/6 changed the active tab's directory, confirmed by event and exit cwd | Validate typed bindings locally. Never pass unchecked selector text through |

The [source paths and proposed guard](yazi-first.md) explain why the app being in the background and a tab being inactive are different. Prefer a dedicated idle session. A file handle must still resolve after hover, even if the chooser returns the requested string.

Small samples, one binary pair, warm local synthetic files. No general timeout guarantee, production plugin state, session enumeration, multi-select, Finder handoff, network volume or Ghostty window correlation proven. Await the right event and confirm the resulting object. A fixed delay cannot certify it.

## F07 · Typed operation over local IPC

**Isolated.** [Swift parent and child](probes/transaction.swift), two anonymous pipes, bounded request count, Codable envelopes and one synthetic `fixture.pin.set`. The observed sequence was read (revision 0, false), verified (1, true), duplicate same receipt (1, true), key conflict, stale revision, stale epoch, missing required Boolean rejected, final read (1, true). No further mutation. No port, launch agent, real desktop permission or production transport. This checks reply semantics under sequential execution. It does not test XPC client identity, concurrency, durable receipts, malformed streaming inputs, action authorization or restart recovery.

## F08 · What is still unmeasured

The [behavior inventory](P0-01-behavior.md) describes current paths. The experiments below would interact with a real desktop or change its configuration. **Propose and approve them separately** in an isolated login or disposable environment.

| Question | Existing evidence | Next controlled measurement |
| --- | --- | --- |
| Window creation, placement, application launch | Prior split, F03 polling and attribution race. Cold vs warm Firefox and existing-instance opens differ. | Time request, process, first AX leaf, matched identity, stable layout, verified focus and first presented frame separately. Include duplicate-window/no-window, late sheet and same-bundle competing launches. |
| Switch, directional focus, movement | F02 measures reads. Native focus uses eval plus pointer. F03 exercises two scripts. | Timestamp both chord and direct dispatch, focus callback, settled tree and render. Include empty, occupied, two screens, float, rapid reversal and nested container boundaries. |
| Dock, undock, lid, sleep and wake | Two banks observed. Config checks and upstream hotfix. No physical transition. | Repeat each transition in both directions. Log display mapping, surviving windows, bank assignment, paused intent, assertions and remote ownership before and after. Never manufacture a persistent sleep preference. |
| WM loss | Earlier normal restart redistributed windows. | In disposable login compare normal restart, forced loss, hung app, backend epoch replacement and stale intents. Verify owner can regain access without replaying old targets. |
| Input and shell | SDK mapping and invisible panel only. | One receiver at a time, all 56 chords and exception contexts. Verify visible placement, nonactivation, click, drag, keyboard access, video fullscreen and mixed scaling. |
| General automation and capture | AX geometry, cross-process synthetic press and ambiguity rejection, source. | Signed test client, explicit grants, positive and denied cases for each app family. Inspect final target and saved/clipboard media independently. |

For timings, propose 100 warm trials per path and at least 20 cold launches per class on the same machine, randomized baseline/candidate blocks, fixed app sets and topology recorded. Retain failures, p50, p95, max, counts and monotonic stage durations. A stable AX frame is a proxy if presentation cannot be observed. Label it accordingly. Never combine incomparable metrics into one speedup. See the [proposed gates](P0-07-roadmap.md).
