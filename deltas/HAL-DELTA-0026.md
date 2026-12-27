# HAL-DELTA-0026 · D47 · Halcyon Input and Settings

- **Status:** applied

**Owner direction · 2026-12-16 Pacific**

Starting point `fc299fa28c3b8dc34cb8eddb6b2a4cbe4c724164`. Move the pointer behavior from LinearMouse into the suite and make it editable in a native app. The owner authorized private APIs and enabled Accessibility for the signed Input app. [One active implementation](HAL-DELTA-0014.md), the [private profile](HAL-DELTA-0016.md) and [shared appearance](HAL-DELTA-0025.md) still apply. Keyboard normalization and shortcuts stay with their existing owners.

## Scope

- A per-login Input process matches the exact device family, vendor and product. It reads back settings from the attached driver and honors the profile separately for each receiver and the built-in trackpad. It never changes global natural scrolling or gesture preferences.
- [Wheel filtering](../apps/input-session/Wheel.swift) subscribes only to scroll events through a [Quartz event tap](https://developer.apple.com/documentation/coregraphics/cgevent/tapcreate%28tap:place:options:eventsofinterest:callback:userinfo:%29). The private sender lookup uses two weakly resolved symbols. [Prior art for the private declarations](https://github.com/linearmouse/linearmouse/blob/342f4a85f4c3598639a3aa98c6e5328e5b30b383/LinearMouse/LinearMouse-Bridging-Header.h) informed the lookup. Unknown senders, ambiguous matches, gestures, missing symbols and denied access leave events alone. Recheck these interfaces on each OS upgrade.
- Open Settings from the clock. Edit one device, apply and try the pointer in the test area. Save with a checked revision. Retry Input requests a fresh application of saved rules after a driver or authorization interruption. It cannot submit an edit. An unreadable preferences file disables saving. Appearance, workspace details and activity remain accessible.
- [Installation and recovery](../profiles/README.md#mouse-and-trackpad) use the enrolled local signing key and the same app maintenance commands as the WM. Use `tools/apps.sh repair input` for a damaged installation. Leave the previous utility inactive. Its files were preserved. No parallel startup, default handler change or keyboard remap is required.

## Implementation and evidence

Input and Settings landed at `fb220b11bffe78ec65856e768965c6fdc36a8ea9` with independent qualification at `990a935271dfd5c32c6b6054db156fc5904bf9cf` and editor recovery at `2152d0cfa9b837a6fd17e2476c0e6c823ad91234`. The companion dotfiles change `0392dc0e6006a10c26b04d0f6c1bf94420ec922c` removes the default install and startup paths for the old utility. Per-device choices stay out of both repositories.

The signed Input service was the sole active pointer utility. The active driver confirmed the trackpad and one USB receiver. The owner confirmed scroll direction. [Measured cost and limits](../docs/performance/input/README.md) distinguish the two-device release from the matched trackpad-only comparison. Another mouse, Bluetooth, a physical sleep cycle and a fresh login remain live checks.

Run `tools/verify-input.sh` for deterministic device, store, event, rendering and sanitizer tests. These two views use built-in fixtures and contain no personal preferences or screen captures.

![Input editor with an unsaved mouse change](../docs/design/settings/input.png)

![Appearance with Ivory selected](../docs/design/settings/appearance.png)
