# HAL-DELTA-0027 · D48 · Keep workspace floats visible through hover

- **Status:** applied

**Owner report and correction · 2026-12-16 Pacific**

The owner reported that Halcyon Settings opened behind a tile. Selecting it once made later raises work, but moving the pointer back to the tile briefly covered Settings again. The behavior was reproduced after [D47](HAL-DELTA-0026.md) at `fb220b11bffe78ec65856e768965c6fdc36a8ea9`. This corrects [D34](HAL-DELTA-0013.md) for cooperating Halcyon windows. The owner retains focus-follows-mouse. No new authority over external apps is implied.

## Contract

A float stays above ordinary tiles on its visible workspace. Clicking a tile or hovering over it may transfer the keyboard there. This must leave the float available for the next click. Move, resize, send, mask, minimize, quit and park still use ordinary window and workspace lifetimes. An empty workspace gets no replacement surface. No timer continually activates the floating app.

- [Shared window](../packages/ui/WorkspaceWindow.swift) · A participating app reads its initial profile rule before first presentation. It sets its own [AppKit level](https://developer.apple.com/documentation/appkit/nswindow/level-swift.property) to 1 for floating and 0 for tiled. Levels remain below macOS palettes. Simply changing a level never orders a hidden window in. Settings opts in. Offline previews stay isolated.
- [Discovery and control](../apps/wm-session/WorkspaceClient.swift) · For a new, profile-floated suite window, the WM keeps the visible slot on the display where it first appeared, even if the pointer gives focus back to a tile. Require a unique majority of its frame on one owner display, a stable process birth and the same display at admission. A configured home takes precedence. This is never a way to reclaim missing memberships. A different grant, process, ambiguous join or unknown layer blocks a write. A parked or masked window receives no layer requests.
- [Ordering](../apps/wm-session/FloatingOrder.swift) · The WM owns the post-admission policy. A cooperating app offers two specific [Accessibility actions](../apps/wm-session/LayerAction.swift). Both must resolve on the matched element before a layer change. Check grant and owner intent again at submission. Recheck the actual level on a later compositor snapshot. No more than two attempts per mismatched lifetime, layer and intent. Normal tracking uses existing snapshots. The outline sits directly above a clear target or at its own level under an overlapping window.
- [Capture](../integrations/capture-ui/Selection.swift) · Clicking a visible float in the window picker must not select a tile underneath it. Omit the capture UI and WM decorations, withhold selection through unidentified level-one windows, and require the same layer, owner, number and frame through release and [source validation](../apps/capture/Source.swift).

## Evidence

`3e42bbeb9ba98741194c2298ac14b4fb14b8729d` contains the workspace correction. `58e9d59537509c5e221bdead905533f9abc458d7` extends the picker. The deployment used the normal signed updater. Both WM refreshes retained all eight existing window assignments, including floating state, with zero pending. Both workspace banks and 56 shortcut registrations returned.

| Check | Result on Apple Silicon, macOS 26.6.2 |
| --- | --- |
| Stock AppKit raise, two independent detached runs | Success replies, 0/10 verified orders in each run |
| Cooperating background [orderFrontRegardless](https://developer.apple.com/documentation/appkit/nswindow/orderfrontregardless%28%29) | 10/10 in each run after a request. The owner still observed a brief reordering at hover with this alone |
| Initial level, repeated tile front requests | 10/10 in each run before any repair. Explicit float → tile → float verified independently. Foreground and frames unchanged |
| Owner-opened Settings over a live tile | 936 overlapping samples, all with Settings above. Tile frontmost in 68, Settings in 761, another app in 107. The owner confirmed initial order and focus in both directions |
| Synthetic selection and capture | A click over the float picks it, an exposed click picks the tile. A different layer, tiny blocker or unknown float withholds the pick. No real media acquired |

The live check used the first signed level-aware WM and Settings builds (`e7d1a38cb78e` and `f2bc99c5167c`). The 90-second local observation used a 24 ms requested interval when both apps existed. It compared visible overlapping frames, levels and foreground process. Samples are correlated and cannot prove every frame. No images, text or input were collected. The follow-up builds (`b9679bb15ecb`, `52cae88f4c57`, Capture `e04ee202ecf1`) share the installed-client check and keep layer requests off hidden surfaces. The probe and headless checks cover the follow-up. The owner test predates that tightening.

## Boundary and repeatability

A stock [AXRaise](https://developer.apple.com/documentation/applicationservices/kaxraiseaction) reply does not prove global ordering. A third-party utility on the live machine also had an unconfirmed raise. The WM keeps verified best-effort ordering for those windows. A higher cooperating window can remain above a normal third-party float. Cross-app fixed levels remain unqualified. [Yabai documents](https://github.com/asmvik/yabai/wiki/Disabling-System-Integrity-Protection) a different mechanism with a system protection change. Halcyon leaves protections and third-party processes intact.

- Run `tools/verify-wm.sh`, `tools/verify-ui.sh`, `tools/verify-input.sh` and `tools/verify-capture.sh` offline. These cover the two banks, delayed appearance, conflicting identities, multiple levels, press and hold, occlusion, placement, retile, masking, expiry and target drift.
- On an already authorized Mac, explicitly run `tools/check-float-order.sh --check-order`. The [probe](../tests/bench/FloatOrder.swift) creates a pair of off-display test windows, checks the foreground and observes only the pair. It cannot be pointed at another app. It stops on a foreground change, a missing peer or a display reaching the test area. There is no automatic grant request.
- For an owner check, open Settings from the clock on an occupied slot, click and hold the visible tile, then hover back. Move the float, switch away and return. Verify both applications accept focus normally, Settings keeps its position and it never follows you to another workspace. Tile it with the existing toggle to release the raised level. No active fallback WM is involved.
