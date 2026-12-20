# Launcher · proposal

**Status · implemented and deployed for owner review.** [D56](../../../deltas/HAL-DELTA-0035.md) records the owner's decisions on behavior. Stages 1–3 and the map bindings are built, pass the offline checks and were deployed on 2026-12-19. That is a test outcome, not acceptance. The implementation notes below list where the build differs from this proposal.

The launcher replaces Spotlight on physical `Cmd+\`` and the system app switcher on physical `Cmd+Tab`. In the owner's keyboard map, physical Command is Alt. These are the keys where rofi's app menu (`Alt+\``) and window menu (`Alt+Tab`) were on the Hyprland desktop. It carries over rofi's history ranking, goes to an app that is already open instead of launching it again, and adds a calculator, utility actions, clipboard history and terminal history. As in PowerToys Run, a leading prefix changes what the query searches.

## Behavior

| Key | Opens |
| --- | --- |
| `Cmd+\`` | Search, by default for apps to launch |
| `Cmd+Tab` | Open windows only |

Typing filters the list. Up and Down, or Tab and Shift+Tab, move the selection. Esc or a click elsewhere closes the panel.

### `Cmd+\``

| Prefix | Searches | Enter |
| --- | --- | --- |
| None | Apps. A calculator row comes first when the query is an expression | Launch, or go there (below) |
| `>` | Clipboard history | Put the item back on the clipboard and close |
| `!` | Terminal history | Copy the command and close |
| `:` | Utility actions | Perform the action |

**Launch or go there.** Enter on an app row:

| The app is | Enter does |
| --- | --- |
| Not running, or running without windows | Launch it on the current workspace, or reopen it |
| Open in one window | Go to that window's workspace and focus it |
| Open in several windows | Drill down: the list shows that app's windows, each with its title and workspace. Enter goes to the chosen one. Esc, or Backspace on an empty query, returns to the results |

Shift+Enter always opens a new window or instance, even when the app is open. An app row shows the workspaces where the app is open, for example `Ghostty   3 · 7`.

**Ranking.** Match quality combines with history. Apps and actions rank by how often and how recently they were chosen, as rofi's history did. Clipboard items keep their history order. An empty query lists frequent and recent apps.

**Matching.** Case-insensitive subsequence matching, with bonuses for a prefix, word starts and initials, so `vsc` finds Visual Studio Code.

**Calculator.** Numbers, `+ − × ÷ ^ %`, parentheses and unary minus, with `sqrt`, `abs`, `round`, `floor`, `ceil`, `ln`, `log`, `sin`, `cos`, `tan`, `pi` and `e`. A small dedicated parser evaluates it, never `NSExpression` or a shell. The row appears only when the query contains an operator or a function call, so typing a number or a name like `pi` alone still searches apps. An invalid expression or division by zero shows no row. Enter copies the result.

**Clipboard history.** This uses the optional history that Input already keeps, which stays off until enabled in Settings. When it is off, `>` says so and links to Settings. The first version searches the 96-character previews Input already provides. Enter restores the item to the clipboard, ready to paste with Cmd+V.

**Terminal history.** Commands come from atuin, which already records the owner's shell history locally and filters out secrets. Typing `!` fetches the recent unique commands once, newest first, and the launcher filters them as you type. Each row shows the command and the directory it ran in. Enter copies the command, ready to paste and edit at a prompt. This matches atuin's own `enter_accept = false` setting: a chosen command is edited before it runs. Shift+Enter also opens a new Ghostty window in that directory. The launcher never runs the command. Atuin's sync is off, so this covers only this Mac's history. When atuin is not installed, `!` says so.

**Utility actions.** Each action reuses an existing WM route or typed suite request. The launcher gains no authority of its own and runs no shell commands. The first set:

- window: solo, fullscreen, float and close, acting on the window that was focused before the panel opened
- workspace: go to workspace N
- power: keep awake for 15 minutes, 1 hour, 4 hours or until stopped, allow sleep, and restart, which still asks for confirmation
- appearance: switch theme
- suite: open a Settings page, open Files at home, and start a Capture mode

**Room for more.** Each search space is a provider that takes the query and returns rows: apps, calculator, clipboard, terminal history, actions and windows. A later behavior, such as unit conversion or file search, becomes another provider with its own prefix. This is not a plugin system: providers are compiled into the suite.

### `Cmd+Tab`

Every open window, each with its title, app and workspace, in focus order. The previously focused window is selected. Typing filters. Enter goes to the window's workspace and focuses it. Pressing `Cmd+Tab` again moves down, so `Cmd+Tab` then Enter returns to the last window. Prefixes do not apply here.

## Architecture

- **Panel.** The bar hosts the launcher as a `prompt` [surface](../../../packages/ui/Surface.swift). It is non-activating, takes keys and shows above full-screen apps. The bar is always running, so the panel opens without a process launch, and the suite gains no login item.
- **Effects stay with their owners.** Under [HAL-OPS](../../../contracts/HAL-OPS.md), only the writer focuses, moves or launches, so the WM performs those. Input restores clipboard items. The bar only sends requests.
- **Key path.** Input sends the new routes `launcher.search` and `launcher.windows` over the existing keyboard link to the WM. The WM sends the open request and a window snapshot to the bar over the authenticated [rail link](../../../apps/wm-session/RailServer.swift). No new process pair or trust check is added.
- **WM additions.**
  1. Focus order, an in-memory recency list of window IDs.
  2. A snapshot on each open. Each window has its ID, bundle ID, app name, workspace and focus rank. A `Cmd+Tab` snapshot adds titles in a second message. A `Cmd+\`` snapshot carries none; drilling into an app asks for that app's titles only. Titles are read through Accessibility with a short timeout, so a hung app cannot delay the panel.
  3. Requests from the bar: titles for one app, go to a window (by snapshot revision and window ID), and launch an app (by bundle ID, with a new-instance flag). Navigation and launch join the existing intent ordering, so a newer keyboard or rail selection wins. Launch generalizes `LaunchSpec` from four fixed apps to any app bundle, keeping its guards and arrival correlation. Workspace assignments from the profile still apply on arrival.
- **Clipboard.** The bar uses Input's existing `history` and `restore` requests. [D52](../../../deltas/HAL-DELTA-0031.md) let only Settings ask for previews. D56 extends that to the bar, only while the panel is searching with `>`. Previews stay in memory and are dropped when the panel closes.
- **Terminal history.** The bar runs `atuin search` read-only, from atuin's standard install locations, once per `!` search. It never installs, configures or restarts atuin. Commands stay in memory and are dropped when the panel closes.
- **Apps.** The bar lists `.app` bundles in `/Applications`, `/Applications/Utilities`, `/System/Applications`, `/System/Applications/Utilities` and `~/Applications`, and rescans when they change.
- **History.** A bar-owned private file, `~/Library/Application Support/Halcyon/Launcher/<profile>.json` with mode 600. It holds use counts and last-use times keyed by app bundle ID and action ID, at most 256 entries. It never holds titles, query text, clipboard contents, commands or window IDs. Each profile has its own file, and Settings can clear it.
- **Privacy.** Titles exist only in WM memory while it reads them, and in the bar while the panel shows them. Titles, clipboard previews and commands are never logged, stored, sent to activity or added to history. Activity records only that the launcher opened and which kind of row was chosen.
- **Appearance.** `HalcyonAppearance` semantic colors, both palettes and live theme changes, like every other surface. The panel uses the [Rooftops](../../design/rooftops/README.md) parts the Appearance panel uses: the title band names the scope, the query sits in a sunken face, results are chamfered faces, and the faceted selector marks the chosen one.

## Keys

Bind physical `Cmd+\`` and `Cmd+Tab` in the owner's private keyboard map. Input's keyboard tap consumes them before Spotlight and the Dock see them. The public example map gets the same bindings. In keyboard bypass, both keys return to macOS.

## Stages

1. **WM.** Focus order, the launcher routes, the snapshot and the three requests over the rail link. Offline fixtures cover stale and superseded requests, a window that closed, and a hung title read.
2. **Bar.** The panel, matcher, app search with launch-or-go-there and drill-down, the `Cmd+Tab` window list, and history. Offline fixtures use an independent second profile. Renders cover both palettes.
3. **Calculator, actions, clipboard and terminal history.**
4. **Keys and deployment.** Map bindings, deployment and a live check, each with owner approval.

## Targets and verification

- From key press to first frame, p95 under 50 ms. From keystroke to updated list with 500 rows, p95 under 16 ms. Record the bar's memory increase with its workload.
- Unit tests for the matcher, prefixes, history decay and calculator. Negative tests for the new requests. Renders for both palettes. Profile isolation.
- Offline checks never touch the live desktop.

## Implementation notes

- **Where it lives.** WM: [launcher requests](../../../apps/wm-session/Launcher.swift), the [controller](../../../apps/wm-session/Controller.swift) and the [rail envelopes](../../../integrations/bar-session/Launcher.swift). Bar: [the panel](../../../apps/bar/Launcher.swift) and [its views](../../../packages/bar/LauncherCard.swift). Matching, prefixes, calculator, history and sources: [LauncherCore](../../../packages/launcher/Search.swift).
- **Pages and clicks stay bare frames** on the rail link, so a bar and WM from either side of an update still agree. Launcher frames use a 256 KiB limit on the bar's stream only.
- **Key status.** The bar's source guard still forbids key status, except for one call in the launcher's `prompt` panel. The panel never activates the bar. The bar supervisor fails a bar that owns focus. That health check is suspended only while the launcher is open and for two seconds after it closes, while macOS hands focus back. The bar records `controlFailed · focus` before any report that would fail it. The query field turns off autocorrection, completion, inline predictions and Writing Tools.
- **A choice is not a stale key.** The WM refuses a key-driven launch or window action if app activation changed after the key, so a late key cannot act on what you moved to. Closing the launcher always hands activation back, so launcher requests carry the focus from when it opened, marked as an explicit choice. A launch then needs only the same workspace, no newer request and a fresh request. A window action, including close, still needs that window to hold focus.
- **Labels follow state.** The snapshot says whether the focused window floats, so the action reads Float window or Stop floating. Both match `:float`.
- **Diagnosis.** `tools/wm.sh status --json` lists the last 24 owner commands with their route, whether the launcher picked them, the outcome and both activation stamps. It also shows where the WM keeps each window by number and the live WindowServer stack. Join the two by window number. Departures are traced too. A window retired while still on screen stays unmanaged until it closes, so it is counted, shown in plain status and recorded in Activity as Window left unmanaged. Nothing records a title.
- **Chords in the query.** While the launcher is open, the bar tells Input, and the keyboard map matches rules as if the bar were the frontmost app. Without that, app-scoped rules for the app underneath would apply, so a terminal's control passthrough would reach the query. Any app activation clears it. The bar has no Edit menu, so the query field handles Cmd+A, C, X, V, Z and Shift+Z itself; AppKit performs them.
- **Copying** a calculator result or a command is a bar-only `copy` request to Input, which owns the pasteboard. It works whether or not clipboard history is on, and has the same 32 KiB limit as a history entry.
- **Apps** are rescanned off the main thread each time the panel opens, instead of watching the folders.
- **Shift+Enter** on an app without a profile route opens or reopens it. macOS has no general request for a new window. Ghostty, Files, Obsidian and Firefox use their profile routes, so they get a new window.
- **Terminal directory.** Shift+Enter on a command asks the WM to open Ghostty in that directory, through the Ghostty route. The WM accepts only an existing absolute directory.
- **Restart** uses the same confirmation as Input's `confirmRestart`, now shared in [SuiteLink](../../../integrations/suite-link/Restart.swift). The live check must show whether macOS asks to let the bar send it.
- **`Cmd+Shift+Tab`** is blocked in both maps, so the system switcher never opens. There is no reverse movement yet.
- **Deferred:** Settings pages (Settings cannot switch pages while it is open, so the action only opens it), activity events, the Settings control to clear launcher history, and the latency and memory measurements, which need the live desktop.
- **Offline coverage:** route policy, going to a window that may have closed, launch configuration, rail envelopes, the bar's clipboard permissions, both maps compiling, and renders in every palette with a live theme change. Not covered offline: stale or superseded requests in the WM controller and a hung title read, because the controller has no offline harness.

## Defaults the owner can change

- Prefixes: `>` for clipboard history, as the owner suggested, `!` for terminal history, after the shell's `!` history expansion, and `:` for actions. PowerToys uses `>` for its shell, which Halcyon does not have.
- Enter on a terminal command copies it. Shift+Enter also opens Ghostty in its directory. Neither runs it.
- `Cmd+Tab` does not confirm on release. It behaves like rofi: repeat to move down, Enter to go.
- Enter on a calculator row copies the result. Enter on a clipboard item restores it without pasting.
