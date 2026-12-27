# HAL-DELTA-0017 · D38 · Capture

- **Status:** applied

**Owner direction · 2026-12-16 Pacific**

Starting point `ebf62866bfdf44825211aa23c5fe9b3af1bfadc6`. For HAL-13, replace the personal still, recording and GIF route with a signed on-demand Halcyon app. The owner explicitly authorized installing the app and switching existing shortcuts, reserving the permission decision and first captures for themselves. Preserve documentation, tutorial and agent-mediated use.

[Halcyon Capture](../docs/phases/SuiteUI/README.md#capture) landed at `2935c314f688e9407078ba2d2089224ca633cc47`. The personal physical-key routing stays in the owner's separate dotfiles commit `b5dceec855ff451564c758fe3448e2df26a8cc76`. Karabiner supplies the same intents. OBS remains the dedicated application recording shortcut. No recorder runs at login. D36 signing applies with a distinct bundle identity. Permission prompts require an explicit button. No agent grant, remote capture endpoint, microphone or upload.

ScreenCaptureKit provides acquisition. Halcyon owns selection, display fencing, recording state, verification, export, the camera-housing status surface and local readback. [Permission panel exclusion](../apps/capture/Controller.swift) was tightened at `39d2615c7ae7827b6124f73330a6ca90acc9f23e`. D39 and D40 add redacted events and the shared UI. A failed GIF conversion can retain a valid MP4. A surviving interrupted file is marked unverified. A repair uses `tools/apps.sh repair capture` under D35, without reviving the retired script.

[Media checks](../tools/verify-capture.sh) run with synthetic content and a private pasteboard. [Measured replacements](../docs/performance/ui-capture/README.md) distinguish post-acquisition work from owner-operated live checks.
