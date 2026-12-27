# HAL-DELTA-0016 · D37 · Product and profile

- **Status:** applied

**Owner decision · 2026-12-16 Pacific**

Starting point `4dfb39f9be70c8ecfd2cde2481c4cefe3b4e1240`. The durable macOS behavior extracted from `arch-hyprland-dotfiles` becomes reusable Halcyon software. This owner's desktop is one profile. Keep its source in **the Git-ignored `profiles/local/` directory in Halcyon**. Port personal choices there as each capability moves. The checkout remains unnecessary at login.

The owner also requested a common themer across all Halcyon apps. Extend [D30](HAL-DELTA-0009.md) to active cross-process appearance. Preserve Swift, the single writer per domain, [native implementation ownership](HAL-DELTA-0003.md), the [passive CLI](HAL-DELTA-0004.md) and the [cutover rule](HAL-DELTA-0014.md). Earlier references to the owner's particular slot count, preferred apps, keyboard positions and exact bar contents continue as parity requirements for that profile. They do not prescribe every desktop.

| Owner | Responsibility |
| --- | --- |
| Reusable suite | Typed actions, guarded effects, layout and visible bank selection, window lifetime checks, routing mechanisms, presentation, resource budgets, authentication, updates, signing and independent qualification |
| Profile | Active slots, chord assignments, initial home and floating rules, protection choices, hover, app preferences, module order, enabled integrations and base theme |
| Local operational state | Verified release receipts, compiled or checked snapshots, live home ledger, per-profile theme override and diagnostics. Signing keys, system grants and credentials stay outside configuration. |
| Still external | Physical normalization and exceptions in Karabiner, vendor apps and unported personal startup and power helpers. Keep existing behavior while moving each integration. |

## Implementation and limits

[Version 1](../profiles/README.md) at `5458c452372d64d182d51833d4c9eb6528a4b9d9` provides a bounded typed schema, Swift validation, private versioned publication and explicit application. [Staged WM checks](../tools/wm_login.py) at `2c369947afe45b99cc6a2e059eedd85b1236381e` run before stopping a healthy writer. Migration from an enrolled bank map to a different map is withheld pending a safe reassignment for parked homes. A profile grants no permissions and cannot execute arbitrary scripts. No profile load, widget or automated test writes dotfiles.

[Shared appearance](../packages/appearance/ThemeSelection.swift) at `32d3102315c142ff130d6316ad1101183a81212b` updates both rails, settings, memory rows and decisions, the simulator and the shadow window. Changes use a profile-scoped preference with invalidation hints and independent readback. The WM has no visible empty-workspace panel. Machine-readable clients and historical fixtures remain stable. New visible apps must subscribe through the shared appearance module. Never recolor another application's content or change system appearance.

[Example](../profiles/example.json) and [installation tests](../tests/desktop_profiles.py) exercise a second setup with no personal files. Compare historical input evidence separately from the private source. [Theme delivery](../tests/bar/Theme.swift) uses two real local processes with private fixture storage. [Preview qualification](../apps/preview/Checks.swift) checks a live draft in a synthetic scene and owner-agent work through both palettes. Passing these checks neither promotes later milestones nor grants desktop effects.
