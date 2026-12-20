# Launcher · proposal

**Status · proposal for owner review.** [D56](../../deltas/HAL-DELTA-0035.md) records the owner's decisions on behavior. Nothing here is implemented yet.

The launcher replaces Spotlight on physical `Cmd+\`` and the system app switcher on physical `Cmd+Tab`. In the owner's keyboard map, physical Command is Alt. These are the keys where rofi's app menu (`Alt+\``) and window menu (`Alt+Tab`) were on the Hyprland desktop. It carries over rofi's combined list and history ranking, adds launch-or-go-there, utility actions and a calculator, and leaves room for more behaviors like the calculator.

## Behavior

| Key | Opens |
| --- | --- |
| `Cmd+\`` | Everything: calculator, windows, apps and actions |
| `Cmd+Tab` | Windows only, with the previously focused window selected |

Typing filters the list. Enter acts on the selected row. Shift+Enter opens a new window of the selected app, even when one is open. Up and Down, or Tab and Shift+Tab, move the selection. Esc or a click elsewhere closes the panel. Pressing `Cmd+Tab` again while the windows list is open moves down, so `Cmd+Tab` then Enter returns to the last window.

| Row | Shown for | Enter | Shift+Enter |
| --- | --- | --- | --- |
| Window | Each open window, with its title, app and workspace number | Go to its workspace and focus it | New window of its app |
| App | An app that is not running, or is running without windows | Launch on the current workspace, or reopen | New instance |
| Action | A matching utility action | Perform it | — |
| Calculator | A query that is an arithmetic expression | Copy the result | — |

A running app appears as its windows, listed individually. Picking a running app therefore takes you to the workspace it is on instead of launching it again. This is also what makes the launcher a finder: every open window is one search away.

**Ranking.** The calculator row comes first when the query is an expression. Otherwise match quality combines with history. Apps and actions rank by how often and how recently they were chosen, as rofi's history did. Windows rank by focus order. An empty query lists windows in focus order, then frequent apps and actions.

**Matching.** Case-insensitive subsequence matching, with bonuses for a prefix, word starts and initials, so `vsc` finds Visual Studio Code.

**Actions.** Each action reuses an existing WM route or typed suite request. The launcher gains no authority of its own and runs no shell commands. The first set:

- window: solo, fullscreen, float and close, acting on the window that was focused before the panel opened
- workspace: go to workspace N
- power: keep awake for 15 minutes, 1 hour, 4 hours or until stopped, allow sleep, and restart, which still asks for confirmation
- appearance: switch theme
- suite: open a Settings page, open Files at home, and start a Capture mode

**Calculator.** Numbers, `+ − × ÷ ^ %`, parentheses and unary minus, with `sqrt`, `abs`, `round`, `floor`, `ceil`, `ln`, `log`, `sin`, `cos`, `tan`, `pi` and `e`. A small dedicated parser evaluates it, never `NSExpression` or a shell. The row appears only when the query contains an operator or function, so typing a number alone still searches. An invalid expression or division by zero shows no row.

**Room for more.** Rows come from a short list of providers: calculator, windows, apps and actions. Each one takes the query and returns rows. A later behavior, such as unit conversion or clipboard history, becomes another provider. This is not a plugin system: providers are compiled into the suite.

## Architecture

- **Panel.** The bar hosts the launcher as a `prompt` [surface](../../../packages/ui/Surface.swift). It is non-activating, takes keys and shows above full-screen apps. The bar is always running, so the panel opens without a process launch, and the suite gains no login item.
- **Effects stay with the WM.** Under [HAL-OPS](../../../contracts/HAL-OPS.md), only the writer focuses, moves or launches. The bar only sends requests.
- **Key path.** Input sends the new routes `launcher.all` and `launcher.windows` over the existing keyboard link to the WM. The WM sends the open request and a window snapshot to the bar over the authenticated [rail link](../../../apps/wm-session/RailServer.swift). No new process pair or trust check is added.
- **WM additions.**
  1. Focus order, an in-memory recency list of window IDs.
  2. A snapshot on each open. Each window has its ID, bundle ID, app name, workspace and focus rank. Titles follow in a second message, read through Accessibility with a short timeout, so a hung app cannot delay the panel.
  3. Two requests from the bar: go to a window (by snapshot revision and window ID), and launch an app (by bundle ID, with a new-instance flag). Both join the existing intent ordering, so a newer keyboard or rail selection wins. Launch generalizes `LaunchSpec` from four fixed apps to any app bundle, keeping its guards and arrival correlation. Workspace assignments from the profile still apply on arrival.
- **Apps.** The bar lists `.app` bundles in `/Applications`, `/Applications/Utilities`, `/System/Applications`, `/System/Applications/Utilities` and `~/Applications`, and rescans when they change.
- **History.** A bar-owned private file, `~/Library/Application Support/Halcyon/Launcher/<profile>.json` with mode 600. It holds use counts and last-use times keyed by app bundle ID and action ID, at most 256 entries. It never holds titles, query text or window IDs. Each profile has its own file, and Settings can clear it.
- **Privacy.** Titles exist only in WM memory while it builds a snapshot, and in the bar while the panel is open. They are never logged, stored, sent to activity or added to history. Activity records only that the launcher opened and which kind of row was chosen.
- **Appearance.** `HalcyonAppearance` semantic colors, both palettes and live theme changes, like every other surface.

## Keys

Bind physical `Cmd+\`` and `Cmd+Tab` in the owner's private keyboard map. Input's keyboard tap consumes them before Spotlight and the Dock see them. The public example map gets the same bindings. In keyboard bypass, both keys return to macOS.

## Stages

1. **WM.** Focus order, the launcher routes, the snapshot and both requests over the rail link. Offline fixtures cover stale and superseded requests, a window that closed, and a hung title read.
2. **Bar.** The panel, matcher, window and app providers, and history. Offline fixtures use an independent second profile. Renders cover both palettes.
3. **Calculator and actions.**
4. **Keys and deployment.** Map bindings, deployment and a live check, each with owner approval.

## Targets and verification

- From key press to first frame, p95 under 50 ms. From keystroke to updated list with 500 rows, p95 under 16 ms. Record the bar's memory increase with its workload.
- Unit tests for the matcher, history decay and calculator. Negative tests for the new requests. Renders for both palettes. Profile isolation.
- Offline checks never touch the live desktop.

## Defaults the owner can change

- `Cmd+Tab` does not confirm on release. It behaves like rofi: repeat to move down, Enter to go.
- Enter on a calculator row copies the result.
