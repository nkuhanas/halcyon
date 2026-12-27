# HAL-DELTA-0025 · D46 · Rooftops with a flat rail

- **Status:** applied

**Owner direction · 2026-12-16 Pacific**

Starting point `7d2a77f26015564e4d9f06007afeeac5a29950a7`. This refines [D37](HAL-DELTA-0016.md), [D38](HAL-DELTA-0017.md) and [D40](HAL-DELTA-0019.md). The native UI engine and profile model remain in force.

The owner chose the Rooftops treatment, a flat rail with distinct meter colors, and **Poimandres Storm** as the active palette. Preserve Ivory and Catppuccin Mocha in the clock menu. Keep the current wallpaper. Give Capture a single vertical pointer moving horizontally beneath its four modes. Use a rolling faceted diamond with two unoutlined orbiting squares and a stationary Reduce Motion state.

- `578ea53` adds the [shared art, controls and rail](../docs/design/rooftops/README.md). The existing version 1 profile admits `ivory`. Previously valid profiles keep their configured base. The owner's explicit preference uses the existing profile-scoped store.
- `be2ed3a` adds the horizontal Capture selection. Initial hover and arrow navigation only choose a mode. An explicit click or Return starts its existing workflow. `969c8ed18b2c72dc944673671c1f9e203adb1184` keeps file delivery in the app and restricts the shared selector's workspace calls to Reduce Motion.
- `1ebdae62c4bc608d6026e640c115579cfe335504` gives primary actions and focused slots contrasting ink in the Ivory simulator and shadow preview. The label test covers the interior of Play and Rebuild at rest and hover. Ivory rose from 1.71 to 6.00 at rest. Every checked pair reached 4.98 or better. A complete accessibility audit falls outside that regression.
- No new hotkey, source, permission, network endpoint, login job, wall clock poll or application destination. Switching the palette does not restart the WM. Existing media shortcuts and output paths remain intact. An older build can use either original palette. Select one before reopening an older profile reader if the base has changed to Ivory. Keep signed repair within Halcyon.

**Implementation evidence**

The normal signed maintenance command updated the enrolled Capture, bar and WM apps. An independent preference read and the active bar both reported Storm. Both panel and bank counts returned to two. The seven live identities retained their home and float state, both visible slots and the selected slot stayed unchanged, and all 56 WM shortcuts registered. Counts reflect one refresh and carry no user window details. Capture stayed on demand.

[Render checks and manual procedure](../docs/design/rooftops/README.md#verification) and [measured costs](../docs/performance/rooftops/README.md) separate synthetic drawing from a live service. Visible motion, real capture delivery and visual preference remain owner observations. No desktop capture or injected input was used.
