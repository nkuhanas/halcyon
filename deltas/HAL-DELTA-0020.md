# HAL-DELTA-0020 · D41 · Themed focus outline

- **Status:** applied

**Owner direction · 2026-12-16 Pacific**

Starting point `6048bc3539a69f070361b9b6be9f1e0f6364baa2`. Draw a thin gradient just inside the focused window, check it, then enable it by default. The desktop tiles edge to edge. Preserve existing window frames, pointer targets, both workspace banks, and intentional floating order. This extends the native WM and [D40](HAL-DELTA-0019.md) presentation roles. It grants no new focus, capture or input authority.

| Source | Change |
| --- | --- |
| `d699ece1462dfc3ee85568ee49e25c0e925c04f4` | Shared two-point outline, two palettes, passive surface and per-profile bar switch |
| `6d49ffbc44c9784b6f786e05f92c2878dee5fe18` | Exclude WM decoration from Capture window selection and display filters |
| `ce56f6ee330a5661e82349e41361f5444920f0af` | Bind the outline to an observed window lifetime, verify stacking, expire stale evidence and publish aggregate health |
| `13c2e4b64d84e0e0ca2c0bb5690016118ae2eedf` | Preserve evidence for the selected target while a press fences adoption. On its own this failed the owner's hold check |
| `b9c7b89921100e49397c0981e31aedb62ffc9e43` | Protect clear edges during application restacking and return behind obstructions. The owner confirmed visibility during the hold |

[Use or disable the outline](../docs/phases/SuiteUI/README.md#focus-outline) from the clock panel. The switch changes decoration only. No profile migration, new permission, separate service, gap, window mutation or replacement WM. A lost signal, unresolved focus or repeated ordering mismatch can leave the window undecorated. [WM contracts and checks](../docs/phases/WindowManager/README.md#focus-outline) distinguish those cases from a layout failure.

[Measurements and limitations](../docs/performance/outline/README.md) separate synthetic rendering, isolated compositor tests, installed observation and owner feedback. The switch stays enabled after verification. A verified compositor order alone cannot prove perceived latency or appearance in every app.
