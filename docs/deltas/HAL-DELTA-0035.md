# HAL-DELTA-0035 · D56 · Launcher behavior

**Owner decisions · 2026-12-19 Pacific**

Starting point `2060affd682f4d9839321dc38f67ef71958e1f85`, after [D55](HAL-DELTA-0034.md). [D53](HAL-DELTA-0032.md) left the launcher on the dotfiles runtime. The owner asked to start drafting it, with rofi's semantics from the Hyprland desktop and their own habits. The agent drafted a design and asked four questions. The [proposal](../phases/Launcher/README.md) describes the resulting design.

## Decisions

| Question | Owner decision |
| --- | --- |
| Base behavior | One combined list with history ranking, as in rofi. If an app is already open, picking it goes to its workspace instead of launching it again. The launcher doubles as a finder |
| Additions | Utility commands and a calculator that evaluates a typed expression, with room for more behaviors like it |
| Window titles | Shown. Titles stay in memory only and are never logged |
| An app with several windows | List each window individually, each showing its workspace |
| Keys | Take over physical `Cmd+\`` from Spotlight and physical `Cmd+Tab` from the system switcher |
| Commands | Halcyon actions such as sleep, restart, theme and Settings pages, not arbitrary shell commands |

## Effect on pinned documents

[SPEC](../../SPEC.md) keeps window titles and activity history out of diagnostics. Both decisions stay within that rule. Titles reach no log, store or activity event. History is a private ranking file of app bundle IDs and action IDs, separate from diagnostics.

Under [HAL-OPS](../../contracts/HAL-OPS.md), only the WM may focus or launch. The proposal keeps every effect in the WM and has the bar send requests.

## Open

The proposal's stages, deployment and the keyboard map change each need owner approval. The `Cmd+Tab` release behavior and the calculator's Enter action are proposal defaults, not decisions.
