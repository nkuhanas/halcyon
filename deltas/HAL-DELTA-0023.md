# HAL-DELTA-0023 · D44 · Choose focus after the windows reflow

- **Status:** applied

**Owner direction · 2026-12-16 Pacific**

At `459d41b5131af6c0f77ec5629a2ef0dcdaa0ef3e`, closing the focused window on workspace 11 could select a window on 3 even though the pointer stayed on 11. Keep the cursor's workspace and use the survivor under it **after** the layout settles. An explicit newer command has priority.

With `focusFollowsPointer` enabled, a passive activation on the other monitor cannot select its workspace while the pointer remains on the selected display. At `89802118e294b4277871c8a2bf7b75667ab9032d` the [WM](../docs/phases/WindowManager/README.md) gained bounded recovery from macOS choosing a managed window on another display. The owner confirmed retention on 11. The next refinement addresses macOS choosing the wrong sibling on the same display.

- `299c987edb75d5ec36b8d5671cf53d7574ba8d2f` supplies the actual verified post-removal [transaction](../apps/wm-session/Transactions.swift) to [focus selection](../apps/wm-session/CloseFocus.swift). Only exposed lifetimes on that workspace can win. Require a fresh topmost hit inside the corresponding measured frame. A stale hit waits for evidence. Do not depend on the prior split, activation order or an arbitrary delay.
- Before a raise, check the same lifetime, unchanged frame, current pointer and deadline again. Recheck before activation. If macOS already chose the window, only the logical selection can need updating. An empty slot retains its invisible receiver. Never move the cursor on close.
- The existing observation schedule can recheck at 32, 100 and 200 ms after commit. Expire at 300 ms. A new owner intent, changed revision, press, display change, launch, stream, suspension or stale identity ends the opportunity. No repeated submitted focus effect. An unmanaged foreground, menu or unknown target cannot authorize a raise.
- [Regression fixtures](../tests/wm/CloseFocus.swift) cover three consecutive closes, the opposite display, delayed activation, a stationary point inside the former window, hit-test lag, same-display siblings and scaled edges. The owner confirmed the expanded tile received focus with the pointer still. The live check establishes the result. A forced wrong-sibling fallback remains a fixture test. Disable hover focus in the private profile to opt out. This policy cannot prevent macOS temporarily activating another app before the reflow completes.
