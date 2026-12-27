# HAL-DELTA-0035 · D56 · Launcher behavior

- **Status:** applied. The owner accepted the launcher on 2026-12-26: "launcher works"

**Owner decisions · 2026-12-19 Pacific**

Starting point `2060affd682f4d9839321dc38f67ef71958e1f85`, after [D55](HAL-DELTA-0034.md). [D53](HAL-DELTA-0032.md) left the launcher on the dotfiles runtime. The owner asked to start drafting it, with rofi's semantics from the Hyprland desktop and their own habits. The agent drafted a design and asked four questions. The [proposal](../docs/phases/Launcher/README.md) describes the resulting design.

## Decisions

| Question | Owner decision |
| --- | --- |
| Base behavior | History ranking as in rofi. `Cmd+\`` searches apps to launch by default |
| An app that is already open | Picking it goes there instead of launching it again. One window: go to its workspace. Several windows: drill down and choose one, each listed with its workspace. Shift+Enter launches anyway |
| Open windows | `Cmd+Tab` is exclusively for searching open windows. `Cmd+\`` does not list them |
| Window titles | Shown. Titles stay in memory only and are never logged |
| Additions | Utility commands, a calculator that evaluates a typed expression, and clipboard history, with room for more behaviors like these |
| Search spaces | As in PowerToys Run, a leading prefix changes the search space. The owner suggested `>` for clipboard history and left the rest of the mapping to the agent |
| Terminal history | Searchable with its own prefix. The owner added this after the first revision |
| Keys | Take over physical `Cmd+\`` from Spotlight and physical `Cmd+Tab` from the system switcher |
| Commands | Halcyon actions such as sleep, restart, theme and Settings pages, not arbitrary shell commands |

The first draft listed every open window in the `Cmd+\`` results. The owner corrected this on the same day: their earlier answer about listing windows individually applied to the drill-down and `Cmd+Tab`. The table above holds the corrected decisions.

## Effect on earlier records

[D52](HAL-DELTA-0031.md) let only Settings ask Input for clipboard previews. Clipboard history in the launcher extends that to the bar, only while the panel is searching clipboard history. Previews stay in memory. The bar can also ask Input to copy a calculator result or a command, and tell Input while the launcher holds the keys so key rules match the bar. It never writes the pasteboard itself.

Terminal history comes from atuin, which the owner's dotfiles install and configure. The launcher only reads it, so the dotfiles ownership boundary is unchanged. Commands reach no log, store or activity event.

[SPEC](../SPEC.md) keeps window titles and activity history out of diagnostics. These decisions stay within that rule. Titles and clipboard previews reach no log, store or activity event. History is a private ranking file of app bundle IDs and action IDs, separate from diagnostics.

Under [HAL-OPS](../contracts/HAL-OPS.md), only the WM may focus or launch. The proposal keeps every effect with its owner and has the bar send requests.

## Deployment · 2026-12-19 Pacific

The owner approved updating the WM, bar, Input and Settings from `fe7cdee` and applying the private keyboard map. `tools/apps.sh update` verified Input `1f68fce150a1`, Settings `4b9be1b4aa10`, WM `ee5f099f8f77` and bar `2ffc7425ceb1`. The installed reader checked the map at 711 positions. After apply, the keyboard reported ready with the WM connected and no refused requests. The map now sends physical `Cmd+\`` to the launcher and `Cmd+Tab` to the window list, and blocks `Cmd+Shift+Tab`. No live launcher use is recorded yet, so the deferred live checks in the [proposal](../docs/phases/Launcher/README.md) remain open.

On first use, the bar supervisor failed and restarted the bar each time the launcher opened, four times in a row, because the bar reported owning focus while the launcher panel was key. The fix exempts only the open launcher panel from that health check. With owner approval, `tools/apps.sh update bar` verified release `a1a361ddfa06`, and the bar returned to active.

That fix was too narrow: the bar failed again on the next launcher use. Typing also engaged macOS AutoFill and text services for the bar. The second fix suspends the focus check only while the launcher is open and briefly after it closes, gives activation back on close, and turns those text services off for the query field. With owner approval, `tools/apps.sh update bar` verified release `0ddb75aebfba`, and the bar returned to active.

The owner reported that chords did not edit the query: the app underneath stayed frontmost, so its key rules applied, and the bar has no Edit menu. Under the owner's standing approval to deploy new builds, Input `0bff7f90b5d4` and bar `3bb47709fbcf` add the launcher key signal and the query's edit shortcuts.

At the owner's request, bar `b024455a3281` draws the launcher in the Rooftops design language of the other panels.

The owner reported that launching Slack did nothing. The WM recorded two launches withheld for focus: the launcher's own close changed activation after the WM stamped the request. Launcher requests now carry the focus from when it opened, marked as an explicit choice. Under the standing approval, WM `f1ac3d13c1ef` carries the fix.

The owner then floated Slack from the launcher and lost it. The label said Toggle floating, so they repeated it to undo it. Afterwards Slack was floating on the current workspace behind a frontmost tiled Ghostty. The WM journal held only counters, so the sequence could not be reconstructed. The action label now follows the window's state. WM status now keeps a command trail and a desk summary and shows the live window stack. Launcher edits also honor the explicit choice at the final focus check. The new view then showed the cause of the loss: Slack's window was no longer managed at all, so it stayed on screen across workspaces. The WM never rematches a live window number it retired. Every departure is now traced, and one that leaves a window on screen is recorded in Activity. Why Slack's window departed remains unknown until it recurs with the trace in place. Under the standing approval, WM `c5ff455ef911` and bar `81dbc2ae5b44` carry these changes.

## Open

The proposal's stages, deployment and the keyboard map change each need owner approval. Stages 1–3 and the map bindings are built and deployed for review, not accepted. The `!` and `:` prefixes, the `Cmd+Tab` release behavior, and what Enter does on calculator, clipboard and terminal rows are proposal defaults, not decisions.
