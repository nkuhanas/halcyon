# Halcyon Media

View pictures, play movies and sound, and make small changes: draw on, redact or crop a picture, or keep only some slices of a movie. **←** and **→** go through the files in the same folder, in name order. Open several files at once and they stay among those. **Edit** or **Trim** on a saved capture opens it here too.

<img src="markup.png" width="600" alt="A synthetic screenshot with an arrow, a rectangle, an oval and a solid black redaction">

Save writes a copy next to the original, such as `screenshot-…-edited.png` or `recording-…-trimmed.mp4`. Every picture is saved as PNG and every movie as MP4. It also copies the image, or the movie file, ready to paste. The original never changes and nothing is ever overwritten.

| Picture | | Movie or sound | |
| --- | --- | --- | --- |
| **P** | Draw | **Space** | Play or pause. Movies start on their own |
| **A** | Arrow | **S** | Start a slice, or end the one under the playhead |
| **R** / **O** | Rectangle or oval | **,** / **.** | One frame |
| | | **⇧←** / **⇧→** | Five seconds |
| | | **↑** / **↓** | Volume, also with the slider |
| **X** | Redact | **R** | Keep everything again |
| **C** | Crop: drag over the part to keep | **⌫** | Remove the slice under the playhead |
| **1**–**6** / **W** | Color, line width | Drag | An end of a slice, or the playhead |
| **⌘Z** / **⇧⌘Z** | Undo, redo | **⌘Z** / **⇧⌘Z** | Undo, redo |
| **⌘S** | Save a copy | **⌘S** | Save a copy |

## What a saved copy contains

- **A redaction replaces the pixels** with solid black, rounded out to whole pixels. The PNG is one flat picture with no layers. The original still shows everything, so delete it if that matters.
- **A crop leaves the rest out.** It applies when you let go, and ⌘Z brings the whole picture back. Crop again to cut closer, or draw on what is left.
- **Slices are joined in order** into one movie, and everything between them is cut. A slice with no end runs to the next one, or to the end of the movie. With no slices, the whole movie is kept. Playback always shows the whole movie, with the cut parts dimmed on the strip.
- **A trimmed movie is encoded again.** Copying the stream would be faster, but it has to start at an earlier key frame and only hides the footage before the cut. The size, codec and sound stay.
- **The volume is for listening only** and is remembered for the next file. A saved copy is as loud as the original.
- Colors are fixed, so a copy looks the same in every desktop theme.

## Formats

- **Pictures:** `avif bmp gif heic heif ico icns jpe jpeg jpg jxl png psd tif tiff webp`. GIFs and animated PNGs move. Drawing on one holds the frame on show
- **Movies and sound:** `m4v mov mp4 mpeg mpg ts` and `aac aif aiff flac m4a mp2 mp3 oga ogg opus wav`. Sound plays but is not trimmed
- **Not opened:** `avi flv mkv webm wma`, which macOS cannot play. The arrow keys pass over damaged files, and over `.ts`, which is usually source code

There is no text tool, zoom, GIF trimming or moving a mark after it is drawn. It has no screen access. The first time you open a file from Desktop, Documents or Downloads, macOS asks for access to that folder.

## Install and check

```sh
tools/apps.sh install media
tools/apps.sh update media     # waits until its windows are closed
tools/verify-media.sh
```

Installing it changes no default app. To make it the viewer, give `io.halcyon.media` the extensions in the [handler plan](../../../profiles/README.md#file-handlers), then run `tools/apps.sh files handlers apply`.

[Marks and redaction](../../../packages/media/Markup.swift) · [Trimming](../../../packages/capture/Trim.swift) · [Checks](../../../tests/media/Checks.swift)
