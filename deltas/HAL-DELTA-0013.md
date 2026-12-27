# HAL-DELTA-0013 · D34 · Workspace-local floating order

- **Status:** applied

**Owner decision · 2026-12-16 Pacific**

Starting point `087a141a8f5f7ba6e430fe25b2a4229ad5074745`. The owner wants floating windows to stay above tiles, behave like normal macOS windows and follow their home workspace. [D32](HAL-DELTA-0011.md) continues to govern activation and rollback.

- A float belongs to one logical workspace. Keep the owner's last visible size and position across parking, unrelated tiling and workspace navigation. Preserve relative order among floats when bringing them above tiles. Leave ordinary mouse handling and keyboard focus with the native applications.
- This applies to owner toggles, automatically floating arrivals and constrained arrivals. It confers no authority over unrelated windows or other workspaces. Explicit solo and workspace fullscreen still temporarily mask non-target windows.
- The order repair is independent of placement and activation. The implementation may request [AXRaise](https://developer.apple.com/documentation/applicationservices/kaxraiseaction) on the same verified window and check [onscreen order](https://developer.apple.com/documentation/coregraphics/cgwindowlistoption/optiononscreenonly) and focus again. No global level changes or private WindowServer calls. Apps can refuse or change focus. Incomplete evidence remains unconfirmed.
- The desktop permissions and operational boundaries are unchanged. [Order fixtures](../tests/wm/Floating.swift) and [owner checks](../docs/phases/WindowManager/README.md) separate deterministic coverage from actual app behavior.
