# HAL-DELTA-0028 · D49 · Yazi, Files and the system viewer

- **Status:** applied

**Owner direction and qualification · 2026-12-16 through 2026-12-17 Pacific**

Starting point `ed1edaec57fbae9d5a9e736be5ba2c780e7bdf12`. The owner authorized two disposable Yazi peers and a scratch reveal, signed Files, Settings and Capture, new Caps+E windows, shared themes, a folder default after checks and a separate trial of the system viewer. The viewer could remain active only after verified delivery. This advances D11 and D17 for local owner requests. No general agent access to live files or automatic replacement of native file dialogs follows from that approval.

[Operator guide](../docs/phases/Files/README.md) · [Cost and reproduction](../docs/performance/files/README.md) · [Original study](../docs/discovery/yazi-first.md)

## Release

Implementation `2a3a3eab75e4ea7200995a38b46d06748bc22605`, evidence `778cd849da1cbc841575c650c001347dfd9d4911`. The local Mac uses the existing pinned signing identity, Swift 6.3.3, Apple Silicon and macOS 26.6.2. Files runs on demand. The signed WM and bar refresh retained the ten original window lifetimes, workspace assignments and selection. No new receiver or keyboard mapping was installed. The desktop remains on the existing native writer.

Halcyon owns file routing, palette projection, receiver verification, app handoff and diagnostics. Ghostty and Yazi continue to render and navigate files. The owner’s local Zsh and Apple Terminal integration is in the dotfiles repository. The suite uses the same signed release workflow as other apps. Halcyon never edits the original Yazi configuration during registration or theme changes.

## Evidence and corrections

| Check | Result |
| --- | --- |
| Real Yazi, private PTYs | Two receivers, two loaded tabs each, eight scratch files. One reveal moved hover to the cold second row. Eight surveys checked the prior selection, three decoys, process lifetimes, focus and clipboard change count. Both children and their private DDS socket were removed. |
| Theme | RGB output and palette IDs changed through Ivory, Mocha and Storm on both receivers. New local `yazi` and `yy` displayed Storm, including the metadata label. `command yazi` retained Mocha. The signed refresh command verified a shell session without changing its tab. |
| Ghostty | The first signed launch failed before registration. Apple's root-owned `/usr/bin/login` was between the two owner processes. A narrow short-BSD-info parent check fixed this. Both endpoints still require owner UID, executable and birth checks. No exception for other root executables. |
| Explicit folder and file | A new signed Ghostty window loaded a Unicode folder on the selected workspace. Reopening the same parent reused it. A different path with a literal dollar expression got a new tab. A file handed off through the same NSWorkspace call as Capture landed on row two. The first test tore down immediately on hover and recorded an unknown outcome. Waiting for the request lock before cleanup yielded a completed run. No screen was captured. |
| System reveal | The previously absent `NSFileViewer` user preference now names `io.halcyon.files`. Fresh tests of `activateFileViewerSelecting`, `selectFile` and `open -R` each reached the intended file and left selection unchanged. A final signed reveal plus both reuse branches retained all nine pre-existing homes and the selected slot. The compatibility preference is individually switchable in Settings. |
| Ordinary folder default | **Unverified and inactive at last check.** Explicit URL delivery worked. NSWorkspace and the legacy UTI tool returned OSStatus −50 for `public.folder`. The concrete content-type variant returned −10815. A single user preference entry was written for `public.folder`. The other 101 handler entries retained identical values. Type, concrete URL resolution and an actual plain `open` still chose Finder. Re-registering just this bundle did not change the result. macOS declined a user-agent reload. No privileged retry, database reset, forced logout or Finder restart. Recheck after a normal future login. |
| Unchanged scope | The existing `public.directory` route, sampled file types, general clipboard contents and native Open/Save workflow were not changed. The picker in Settings requires an explicit separate Apply for any document type. Apps that target Finder directly can still open Finder. |
| Automated checks | Clean debug/release, isolated signing and association fixtures, reserved paths, UI renders, negative authority checks, sanitizer suites, passive observation, shadow and offline replay passed. The two historical R1 numerical gates still exit 2. The earlier shadow measurement limitations remain historical. |
| Outside these checks | No physical chord was injected. Live Capture recording and real user document-type changes were not part of this run. Concurrent user changes, large or unavailable volumes, future OS behavior and broad third-party compatibility remain unqualified. |

## Recovery

Use **Settings → Files → Open Finder** for a single Finder window. Turn off the viewer switch to stop routing standard reveals through Files. The folder association is independent. If it becomes active after login, choose Finder in the folder section and check an ordinary folder. Leave unrelated type associations alone. Never clear Launch Services wholesale. For uncertainty, inspect Activity and the visible tab before requesting another operation. A directly invoked Yazi or a custom config remains available if an installed helper cannot start.
