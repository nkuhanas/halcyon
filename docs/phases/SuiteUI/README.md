# Activity, focus and Capture

**Right-click the clock on either display** to open Activity. A regular click opens settings and includes an **Activity** button. Press the same clock shortcut or the close button to dismiss the panel. Your current app keeps keyboard focus.

<img src="../../design/rooftops/native/activity.png" width="420" alt="Recent activity with screenshot, placement hold, repair and workspace feed events">
<img src="../../design/rooftops/native/appearance.png" width="400" alt="Clock settings with Activity, Focus outline enabled and Poimandres Storm selected">

The images here use synthetic data. The real panel shows only your local events.

- **Recent** omits routine startup chatter. **Issues** includes warnings, errors and crashes. An issue is historical evidence and may since have recovered.
- Scroll or use **‹** and **›** to page through the latest 96 journal rows. The first page follows new events. An older page keeps its first row while that row is retained. Hover a row for the build and session.
- A short-lived warning below the primary clock passes clicks through. A disconnected workspace feed, interrupted session or uncertain display guard has a six-second grace period. A repair withdraws the warning. Critical errors can appear immediately. Capture shows its own status. The bar suppresses new banners when a popover or Halcyon Capture is active.
- **Mute alerts** lasts until **Resume alerts** or a bar restart. It leaves the journal and Capture controls available. Brief notices use the existing bar process. There is no system notification permission, notification daemon or new key binding.

<img src="banner.png" width="360" alt="Passive banner reporting stale workspace data">
<img src="compact-mocha.png" width="376" alt="Compact activity panel in Catppuccin Mocha">
<img src="issues-mocha.png" width="420" alt="Issues filter with a retained warning and placement error">

## Focus outline

**Click the clock → Focus outline** to toggle the selected window's border. It starts on. Each profile remembers its own switch, including across restarts. Change the palette in the same panel to recolor it immediately. Neither action needs the WM to restart.

<img src="focus-storm.png" width="576" alt="Poimandres Storm. A cyan to mint edge identifies the focused editor beside an unmarked terminal.">
<img src="focus-mocha.png" width="576" alt="Catppuccin Mocha. The same focused editor has a blue to mauve edge.">

The gradient occupies the inner two points of the focused tile or float. Its mouse events pass through. The outline preserves tile sizes and the gaps between them. A floating window can cover the focused tile and its edge. Holding the mouse button or selecting text inside an unchanged window keeps the mark. It disappears on empty workspaces, while moving the window, in WM fullscreen, while streaming, or if the WM cannot identify a safe foreground window. It can briefly vanish while evidence catches up. The corner radius is shared across apps.

For a missing or delayed outline, run `tools/wm.sh status`. The [WM guide](../WindowManager/README.md#focus-outline) explains the sampled states, suppression and recovery. See [measured costs](../../performance/outline/README.md) for rendering and foreground checks.

## Investigate a problem

Run these from the Halcyon checkout. The log uses the current user's private journal. For the fastest reproduction, start the live view, perform one action, then stop following with Control-C.

```sh
tools/apps.sh status
tools/apps.sh log --issues --since 2h
tools/apps.sh log --app wm --since 15m --json
tools/apps.sh log --app capture --follow
tools/apps.sh log --journal-only --limit 20
```

Use `--session` with the 12-character run ID from the row to narrow a query. JSON emits one record per line. The bar's health page (`tools/bar.sh status --json`) reports `activityFeed`, nonempty incremental `activityBatches` and `alertsMuted` via its existing heartbeat. Live means subscribed and seeded. A snapshot has no working subscription. A history gap means some changes may be absent. On unavailable storage, reopen Activity to refresh. Lock, sleep and display reconfiguration retire the old view. A new seed never generates retrospective alerts.

[Activity](../../../packages/activity/Activity.swift) accepts controlled event names, typed causes, counts, timestamps, a short build digest and a per-run correlation ID. There are no titles, app arguments, filenames, captured pixels, keystrokes, clipboard contents, account names or raw error text. The WM guardian and bar supervisor report failures and recoveries. A placement hold clearing can mean a window closed. It does not prove a placement. Capture, interactive preview and shadow sessions also report their own lifecycle. The passive observer CLI and media inspection do not start a logger.

- The local store is `~/Library/Logs/Halcyon/events.sqlite3`, private directory and file, 4 MiB file guard, 4,096 retained rows and seven days by default. Writes prune. Reads exclude expired rows. `tools/apps.sh log --retain-days 14` changes retention, accepting 1–30 days. Shortening it removes older entries. This guide makes no preference changes.
- Each producer has a 64-entry lane, eight slots reserved for urgent events, a utility writer and a bounded exit flush. The next successful transaction can report lost entries. Storage failure, sudden exit or a saturated log can leave gaps. Reporting cannot block desktop operations.
- The CLI can additionally read the first line of matching Halcyon crash reports in the owner's diagnostic folder. [Header reader](../../../tools/activity-read/Reports.swift) limits and validates the [Apple report metadata](https://developer.apple.com/documentation/xcode/interpreting-the-json-format-of-a-crash-report). It uses the report timestamp and does not ingest a crash body. These supplemental records stay out of the bar and the journal. `--journal-only` skips them. Absence of a report cannot establish a clean exit. Guard and OS evidence may refer to the same incident.
- [Event signals](../../../packages/events/Events.swift) are untrusted per-user invalidation hints. Commit precedes publication. Consumers subscribe before reading and recover from a replaced store, sequence gap or invalid entry by reseeding. Signal loss can delay a change until the next hint or explicit refresh. One reader per bar session serves every display. The interactive CLI follower also rechecks after a timeout. A same-user process can tamper with local files. The log is diagnostic evidence, never authentication.

## Capture

Open **Halcyon Capture** in your Applications folder. When screen access is available the [chooser](../../design/rooftops/README.md#one-marker-for-capture) has one diamond below the four modes. Hover or press **←** and **→** to move it. Press **Return** to use the selected mode, click a mode directly, or press **Esc** to dismiss. The following are this owner's physical routes. The app accepts named modes without knowing which keyboard generated them.

| Shortcut | Result |
| --- | --- |
| Caps+A | Immediately save and copy a PNG of the display under the pointer |
| Caps+S or Print | Drag and release on one display. For a window, press Space and click it |
| Caps+R | Select a region, optionally enable Mac audio, then press Return or Record. Repeat Caps+R to finish the MP4 |
| Caps+Fn+S or Fn/F18+Print | Select a region for a silent GIF. Repeat to finish |
| Caps+Command+S or Command+Print | Stop a recording |
| Caps+Shift+C | Turn [clipping](README.md#clipping) on or off |
| Caps+C | Save the last moments as a clip |
| Caps+Shift+S or Shift+Print | Keep the separate OBS workflow |

In **Space** mode you can select a participating Halcyon float directly, including Settings. Click the exposed part of a tile to choose that window instead. The [picker](../../../integrations/capture-ui/Selection.swift) ignores the focus strips and its own controls. An unrecognized work-layer float blocks the tile under it. If the highlighted window changes identity, layer or frame, release and choose again.

Esc cancels selection. For recording, drag to reposition or resize. Arrow keys nudge by one point and Shift increases the step to ten. Selections stay on their starting display. The preview reports actual output pixels. The compact timer expands on click and offers **Stop**. It sits below the camera housing on a notched screen and floats below the rail on other displays. This is an ordinary nonactivating AppKit panel. No private cutout API is needed.

<img src="../../design/rooftops/native/cards.png" width="820" alt="Synthetic Capture chooser, timer, saved-file cards, permission panel and region recording controls">

PNG files go to `~/Pictures/Screenshots`, MP4 and GIF files to `~/Movies/Recordings`. Drag the thumbnail to attach a file, or use Open, Copy path, Markdown and the PNG Copy button. **Edit** on a PNG and **Trim** on an MP4 open [Halcyon Media](../Media/README.md). The save preview remains for about seven seconds and extends while hovered or dragged, up to another minute. Markdown links are local. Share the file separately if the reader is on another machine.

[Acquisition](../../../apps/capture/Source.swift) uses [ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-in-macos) and the [recording output](https://developer.apple.com/documentation/screencapturekit/screcordingoutput). A launch can check access. Only the explicit permission button may request it. After granting, reissue the shortcut. Capture never starts from an old permission request. No upload. Only [clipping](#clipping) can use the microphone, and only when asked. Mac audio is opt-in for MP4. Protected content, display changes or a disappearing window can limit capture. The selector refuses ambiguous or changed targets. A banner suppression hint is best effort, never a guarantee that a frame excludes all other UI.

The recorder requests 30 fps H.264 up to 4096 × 2304 or its portrait equivalent for at most four hours. GIF uses a 15 fps timebase, fits 800 × 900 and stops at sixty seconds. Sparse video timestamps can produce fewer GIF blocks. A conversion failure can preserve a validated silent MP4. An interrupted file with uncertain completion is marked unverified. Check the recording before relying on it. ESC during selection and Stop while recording have different meanings. Normal saves use private files, same-volume publication and collision-safe names.

### Clipping

While clipping is on, Capture keeps the last 15 seconds to 2 minutes of one display, so you can save something that already happened. It starts off and records the display under the pointer. The bar's `clip` item shows a filled dot while it is on. Hover for a summary or click for controls. Set the length in **Halcyon Settings → Capture**.

- Footage stays in the memory of a [separate Capture process](../../../apps/capture/Clipping.swift). Locking, sleeping or switching users discards it, and clipping resumes with an empty buffer when you return. Turning it off ends the process.
- The [buffer](../../../packages/capture/Clip.swift) is 30 fps HEVC in two-second segments. A save waits for the current segment, so a clip runs up to two seconds past the key press and up to two seconds over its length. Saving rewraps the segments without encoding again and writes `clip-*.mp4` to `~/Movies/Recordings`.
- Clips include the Mac's sound. **Add mic** on the bar's clip card adds your microphone and **Mute mic** removes it, without losing footage. It starts off, and the choice is kept per desktop profile. macOS asks for permission the first time. If the microphone is missing or refused, the card says so and clipping carries on without it.
- **Mic level** on the same card sets how loud your microphone is in clips, from 0 to 200%, without changing the Mac's own input level. It applies from that moment on, and a saved clip cannot be rebalanced, because the two sounds are already one track. Above 100% a loud voice can distort.
- The Mac and the microphone are [mixed as they arrive](../../../packages/capture/Clip.swift) into one track, since a segmented movie allows only one. Gaps become silence, because the writer holds back the picture while sound is behind.
- Halcyon's own overlays are left out, as in other captures.
- If the display disconnects, clipping starts over on the display under the pointer. Stopping it from the macOS recording menu turns it off.
- `tools/apps.sh update capture` waits until clipping is off.

### Agent-readable media

Give the agent an explicit local file. These commands have no live acquisition fallback. They do not locate the newest screenshot, touch the general clipboard or prompt for access.

```sh
capture="$HOME/Applications/Halcyon Capture.app/Contents/MacOS/halcyon-capture"
"$capture" inspect "$movie"
"$capture" frame "$movie" 1.6 > frame.png
```

Set `movie` to the chosen MP4 path first. Use a fresh output path. `inspect` also accepts PNG and GIF. The result includes dimensions, format, duration, audio-track presence and image count where applicable. A track does not prove audible sound. Frame extraction returns PNG bytes on stdout and refuses times outside the movie. Permission to inspect one file grants no authority to start a capture.

## Build and check

```sh
tools/build.sh release
tools/verify-ui.sh
tools/verify-activity.sh
tools/verify-capture.sh
tools/verify-bar.sh
tools/verify-wm.sh
tools/verify-shadow.sh
python3 -B tests/suite_cost.py --verify
python3 -B tests/outline_cost.py
```

To inspect the same components without starting a second bar, use the private render harness. It builds real AppKit views and invokes the same control callbacks over synthetic state.

```sh
tools/build.sh release halcyon-ui-check
out="$(mktemp -d)"
.build/release/halcyon-ui-check render "$out"
open "$out/activity.png" "$out/focus-storm.png" "$out/focus-mocha.png"
```

[Architecture and reusable Swift example](../../decisions/HAL-ADR-0002.md) · [Qualification and costs](../../performance/ui-capture/README.md) · [Capture](../../../deltas/HAL-DELTA-0017.md) · [Logging](../../../deltas/HAL-DELTA-0018.md) · [UI and events](../../../deltas/HAL-DELTA-0019.md)
