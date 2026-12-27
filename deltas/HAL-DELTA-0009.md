# HAL-DELTA-0009 · D30 · Multiple appearances

- **Status:** applied

**Owner decision, 2026-12-15** · Support multiple Halcyon themes and make Poimandres Storm the default. Preserve Catppuccin Mocha as an option. The starting point is `3b2414b5f6c6d07a6a0691ff3bddb44dda2981ee`.

**Implementation** · [Bar and picker](https://github.com/nkuhanas/halcyon/commit/aeaf9d30542661b7f0ee73b70ebee897222aac32) and [interactive previews](https://github.com/nkuhanas/halcyon/commit/5938444a754731729dae1c9c29b0f1879501f510). The shared [Swift palette](../packages/appearance/DesktopTheme.swift) resolves the selected theme for both rails, clock settings, RAM list and confirmations. The offline and shadow windows read the same selection on opening or regaining key status. Archived rendering fixtures retain their original colors.

**Compatibility** · The owner can reverse this choice under **Clock → Theme**. The active bar stores a single Halcyon preference for the next launch. Unknown settings default to Storm. No external app, terminal, system appearance, wallpaper or binding changes. [Tests and evidence](../docs/phases/IndependentBar/README.md) include original Catppuccin pixel parity, both themes' controls, and separated preview checks.
