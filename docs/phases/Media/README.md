# Halcyon Media

Draw on or redact a screenshot, or cut the start and end of a recording. Take a capture and press **Edit** (PNG) or **Trim** (MP4) on its card. You can also open **Halcyon Media** and choose files.

<img src="markup.png" width="600" alt="A synthetic screenshot with an arrow, a rectangle, an oval and a solid black redaction">

Save writes a copy next to the original, such as `screenshot-…-edited.png` or `recording-…-trimmed.mp4`. It also copies the image, or the movie file, ready to paste. The original never changes and nothing is ever overwritten.

| Screenshot | | Recording | |
| --- | --- | --- | --- |
| **P** | Draw | **Space** | Play or pause the kept part |
| **A** | Arrow | **I** / **O** | Start or end at the playhead |
| **R** / **O** | Rectangle or oval | **←** / **→** | One frame, or one second with Shift |
| **X** | Redact | **R** | Keep everything again |
| **1**–**6** / **W** | Color, line width | Drag | Either end, or the playhead |
| **⌘Z** / **⇧⌘Z** | Undo, redo | **⌘S** | Save a copy |

## What a saved copy contains

- **A redaction replaces the pixels** with solid black, rounded out to whole pixels. The PNG is one flat picture with no layers. The original still shows everything, so delete it if that matters.
- **A trimmed movie is encoded again.** Copying the stream would be faster, but it has to start at an earlier key frame and only hides the footage before the cut. The size, codec and sound stay.
- Colors are fixed, so a copy looks the same in every desktop theme.

It opens PNG images and MP4 movies. It does not trim GIFs, add text, crop, zoom, or move a mark after it is drawn. It has no screen access and declares no file types, so installing it changes no default app.

## Install and check

```sh
tools/apps.sh install media
tools/apps.sh update media     # waits until its windows are closed
tools/verify-media.sh
```

[Marks and redaction](../../../packages/media/Markup.swift) · [Trimming](../../../packages/capture/Trim.swift) · [Checks](../../../tests/media/Checks.swift)
