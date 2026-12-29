# Rooftops

[Poimandres Storm](sheets/03-Desktop-Storm.svg) · [Ivory](sheets/01-Desktop-Ivory.svg) · [Decision D46](../../../deltas/HAL-DELTA-0025.md) · [Measured cost](../../performance/rooftops/README.md)

Click the **clock** to switch between Poimandres Storm, Ivory and Catppuccin Mocha. Right-click for Activity. **RAM** opens the process inspector. Choosing a theme updates the current profile and leaves other profiles, wallpaper, keyboard routes and macOS appearance alone.

![The same 34-point rail rendered in Storm, Ivory and Mocha. Hardware readings keep their own colors. The skyline shown here has since been removed from the rail.](native/rail.png)

## One marker for Capture

Open **Halcyon Capture** from Applications. If screen access is missing, the existing permission card appears. No permission prompt fires on launch. With access, hover a mode or press **←** and **→**. The selection wraps between Region and GIF. The diamond points up and travels below the active mode. The description changes with it. **Return** or a click chooses the mode. **Esc** leaves the chooser. A direct mode shortcut still skips this step.

<img src="native/mp4.png" width="426" alt="MP4 selected with one centered upward diamond below the video button">

[Watch the selector move](native/chooser.gif) · [Inspect the recording and receipt cards](native/cards.png)

The animation uses detached Swift drawing with a scripted 25 fps timeline. It shows the intended motion. Desktop frames, live input timing and screen contents were never recorded. The [actual view](../../../integrations/capture-ui/IslandView.swift) creates a single mouse-transparent child. [Button geometry](../../../integrations/capture-ui/Island.swift) defines the four stops. An interrupted slide uses the current presentation offset. Its 140 ms ease-out never delays an action or moves a hit box. Hover, arrow repeats and stale releases cannot start a capture. A file drag originates in [the host](../../../apps/capture/IslandWindow.swift).

## Native panels

<img src="native/appearance.png" width="400" alt="Clock settings with three palettes, the current profile and the outline switch">
<img src="native/confirm.png" width="384" alt="Ivory confirmation for a synthetic browser process. Cancel is prominent.">
<img src="native/activity.png" width="420" alt="Activity in Storm with Recent and Issues buttons">

All examples use invented content. The AppKit views share [semantic colors](../../../packages/appearance/Rooftops.swift), [controls](../../../packages/ui/ControlFace.swift) and [paper and title drawing](../../../packages/ui/Rooftops.swift). The tilted skyline and gold links appear in the heading. Fainter paired rules, a four-point dot grid and an engraving carry the same motif below. Flat rail items use fine separators. A pointed tab marks focus, a solid block marks another visible space, a square marks occupancy, a diamond marks missing counts and dashes mark stale state. Active popovers underline their source.

- Keep titles, values and controls out of the art. The two local SVGs ship in the Swift executable. AppKit rasterizes each part on demand and caches at most one rendition per palette. The engraving uses its final opacity and maximum 208-point size at 2×.
- Use the [faceted selector](../../../packages/ui/Selector.swift) for persistent choices. Its tip holds the pointing axis. The body rolls once in 4.8 seconds and two unoutlined squares orbit in 3.2 seconds. Only the small selector view owns a display link. It requests 24 fps within 15–30 while visible. Reduce Motion gives a still mark and immediate selection changes. Hidden, occluded and detached markers stop.
- Keep the rail, meter providers and WM event-driven. A decorative view has no action or accessibility target. Keyboard selection and button labels remain part of the real controls.

## Editable sheets

| Sheet | Poimandres Storm | Ivory |
| --- | --- | --- |
| Desktop and workflow | [03](sheets/03-Desktop-Storm.svg) | [01](sheets/01-Desktop-Ivory.svg) |
| Color, typography and controls | [04](sheets/04-Interface-Storm.svg) | [02](sheets/02-Interface-Ivory.svg) |
| Title band and paper detail | [06](sheets/06-Panels-Storm.svg) | [05](sheets/05-Panels-Ivory.svg) |
| Capture states | [08](sheets/08-Capture-Storm.svg) | [07](sheets/07-Capture-Ivory.svg) |

These SVGs are design references. They contain original drawings with schematic scenes and no wallpaper or desktop captures. The native fixtures above show what ships. The simulator and shadow workspace retain their own information layout and inherit the three palettes.

## Verification

Run `tools/verify-ui.sh`, `tools/verify-bar.sh`, `tools/verify-capture.sh` and `tools/verify-wm.sh` for the installed components. Run `tools/verify-shadow.sh` for the preview and independent historical checks. The bar verifier checks [previous images](historical.sha256) separately from [current render hashes](bar.sha256) on the reference OS. macOS draws four panels for the displays that are connected. Those hashes are from a Retina display, and [a second set](bar-1x.sha256) covers a Mac without one. Compare pixels on OS or font changes before updating a reference. Never overwrite an earlier phase's evidence.

For a visible check, move rapidly between the four modes, reverse direction, wrap at each end and press Esc. Only one diamond should move. Check the Appearance panel and RAM review without ending a process. A keyboard or pointer selection must remain obvious with motion disabled. These owner checks are independent of offscreen render parity.
