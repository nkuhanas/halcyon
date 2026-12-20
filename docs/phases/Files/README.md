# Halcyon Files

[Owner scope](../../../deltas/HAL-DELTA-0028.md) · [Measured cost](../../performance/files/README.md) · [Existing file workflows](../../discovery/yazi-first.md)

## Use it

- Press **Caps+E** in the owner's profile for a new Yazi window at Home. Each such window has its own Ghostty process.
- Open **Clock → Halcyon Settings → Files** (⌘5). **Downloads** and **Open Folder…** explicitly target Yazi, even when macOS chooses Finder. **Open Finder** opens Home in Finder once.
- Use the **Yazi** button on a saved capture to see the file in its folder. **Open** still opens the file in the chosen application.
- In apps that use the default viewer, **Show in Finder** or **Reveal** brings up Yazi. The requested file is hovered, without toggling Yazi's selected files. The app also supplies **Reveal in Yazi** as a macOS Service for one local file URL.
- Use **Clock → Theme** or **Settings → Appearance** for Poimandres Storm, Ivory or Catppuccin Mocha. The same palette supplies the manager, modes, tabs, current row, borders, menus, status, Git marks and common file groups. Dark themes retain terminal transparency. Ivory paints the base. Ghostty's own terminal colors remain independent.

```sh
# Anywhere on the installed Mac
open -a "Halcyon Files" "$PWD"
open -R "$PWD/README.md"                   # if the file exists and the viewer honors the setting

# From the Halcyon checkout
tools/apps.sh files status --json
tools/apps.sh files browse "$PWD" --json
tools/apps.sh files reveal "$PWD/README.md" --json
tools/apps.sh files theme
tools/apps.sh log --app files --limit 10
```

`browse` and `reveal` require absolute paths. An explicit reveal never runs the file. Terminal receipts distinguish `window`, `tab`, `existing` and `none`, elapsed microseconds, verification and whether the terminal was presented. A verified hover and a foreground change are separate facts. A CLI refusal exits 1. An uncertain effect exits 2. Check the visible session before making another request. A missing post-action observation cannot authorize replay.

## Three independent preferences

| Setting | What it controls | Observed on macOS 26.6.2 |
| --- | --- | --- |
| Default folder app | Launch Services for `public.folder`. Verify both the type and an actual folder. | The per-user preference named Halcyon, but the running system resolved Finder for Home and an ordinary test folder. Plain `open` opened Finder. |
| Route “Show in Finder” to Yazi | `NSFileViewer` for apps that honor the user’s viewer preference | Fresh clients using `open -R`, `activateFileViewerSelecting` and `selectFile` reached the correct row in Yazi. Cached clients might need reopening. |
| Reuse Yazi on this workspace | The active Halcyon profile | An exact folder reused the active tab. A different folder opened a new tab and retained the previous one. Disable to always start a new window. |

The file viewer switch is a compatibility setting. A program can still ask Finder directly. Settings refuses to overwrite an unknown third-party viewer. Turning this switch off removes the Halcyon viewer preference and leaves folder and document choices alone. The public folder API can fail. Recheck `tools/apps.sh files status --json` and a plain folder open after a normal subsequent login. `folders: false` means that the folder default was not verified, even with `viewerPreference: "halcyon"`. Do not reset the Launch Services database to troubleshoot this.

For a document type, choose a sample in **Files**, choose an installed app and press **Set Default**. This reads the type, leaving the sample closed. Associations apply to the type throughout the account. The page deliberately excludes broad types, apps, packages, executables and scripts. Native Open and Save panels stay intact.

## How a request is handled

1. [Launch Services, Apple events or a Service](../../../apps/files/FolderDelegate.swift) deliver local URLs. Files accepts bounded batches. It receives Apple events addressed to its own bundle. No Finder injection, input synthesis, clipboard writes, screen capture, background watcher or permanent server is involved. [The app link](../../../apps/files-link/FilesLink.swift) confirms delivery to the app only.
2. [Files](../../../apps/files-session/FolderBroker.swift) validates the path and records device, inode, kind and birth for the item and canonical parent. Requests share a bounded login lock. A [workspace match](../../../apps/files-session/Workspace.swift) needs a fresh active WM checkpoint and one independently visible Ghostty window with matching process birth and window identity on the selected slot. A different visible display alone is insufficient.
3. Only a single healthy, idle, registered receiver is eligible for reuse. A matching active parent stays active. Another parent gets a new tab, preserving the previous tabs. A busy, full, unknown or ambiguous session gets no tab operation. A fresh window is the fallback before dispatch. A one-use, short-lived private ticket binds the issuer, profile and folder lifetime. The [host](../../../apps/files-session/Host.swift) enrolls in the local graphical login and replaces itself with Yazi. [Registration](../../../apps/files-session/Receivers.swift) checks both process lifetimes and accepts only a direct Ghostty parent or the system login intermediary.
4. [Readback](../../../apps/files-session/RevealPeer.swift) requires the expected loaded tab, directory, row and receiver before one `reveal --no-dummy`. Verify the new hover and unchanged selection, other tabs, foreground witness and clipboard change count. The clipboard contents stay unread. No title or path enters Activity. A change of workspace, grant, process, target, tab or attention can stop a request. There is no atomic transaction with another program. A dispatched request with lost evidence stays unconfirmed.
5. The limits include eight pending URLs, 64 registered sessions, nine tabs per response, 128 selections per tab, an 8,192-entry target scan, a 64 KiB readback, and 450 ms per tool call inside a 4.5 s request budget. These limits bound retries and child work. Filesystem calls on a stalled external mount can still block. The operating system and Yazi remain independent.

## Install, theme and maintain

Use the [suite's local signing workflow](../../../deltas/HAL-DELTA-0015.md) and an active [profile](../../../profiles/README.md). The qualified versions are Ghostty 1.4.0 in Applications and Homebrew [Yazi and ya 26.8.15](https://github.com/sxyazi/yazi/tree/1f3588d6f4ef80122089db70e670a0eb757f20fe). Requalify the [DDS](https://yazi-rs.github.io/docs/dds/) command grammar and independent readback before changing the version guard.

```sh
tools/apps.sh install files       # first installation, no default change
tools/apps.sh update files        # subsequent signed release
tools/apps.sh files status
```

`tools/apps.sh files folder-default` makes one explicit [macOS association request](https://developer.apple.com/documentation/appkit/nsworkspace/setdefaultapplication%28at%3Atoopen%3Acompletion%3A%29). This is a separate owner action. Settings exposes that choice and the separate viewer switch. No install command silently claims a handler.

`tools/apps.sh files handlers check` compares the [handler plan](../../../profiles/README.md#file-handlers) with Launch Services without changing it. `tools/apps.sh files handlers apply` saves the prior handlers privately, applies the plan and confirms it. Like `folder-default`, this is a separate owner action. See [D55](../../../deltas/HAL-DELTA-0034.md). Updates to Capture, Settings, the bar and the WM follow their existing release paths.

[The overlay](../../../apps/files-session/Palette.swift) lives in `~/Library/Application Support/Halcyon/Files/<profile digest>/`. It links to the normal config, openers, plugins and keymap. The original `~/.config/yazi/theme.toml` remains available for standalone use. Registered sessions read the new theme on a clock or Settings change. Color reload does not reassign a tab. Use `tools/apps.sh files theme` to retry a missed palette refresh.

In the owner’s dotfiles, local interactive Homebrew `yazi` and `yy` in new Zsh sessions use the signed `terminal` entry. A shell window may receive colors but is never a file-management target. Existing shells can load the updated `terminal/yazi.zsh` or start a fresh shell. `command yazi`, another executable, SSH, nested Yazi, or an explicit `YAZI_CONFIG_HOME` retain their original configuration. A custom runtime directory can receive initial colors without joining the live registry. No change to existing unmanaged tabs is required.

## Verification

```sh
tools/verify-files.sh              # release gate, debug, release, ASan, TSan, fixtures and cost archive
tools/verify-input.sh              # Settings layouts and controls
tools/verify-capture.sh            # saved-result controls with synthetic media
```

The following are opt-in with real Yazi in private PTYs. They never target existing tabs. The second command issues one real scratch reveal and requires separate permission on a new machine.

```sh
tools/verify-files.sh --scratch-read
tools/verify-files.sh --scratch-reveal
```

For a signed desktop check, start on a local test workspace with no existing managed Yazi receiver. Use a temporary directory with a space, Unicode, two files and a second directory. Verify `open -a "Halcyon Files"`, the exact hover via `open -R`, and plain `open` separately. Confirm the palette, lack of selection change, original tab after opening another directory, workspace membership and clean exit. Only close the test windows. Use the [decision record](../../../deltas/HAL-DELTA-0028.md) for actual results and open boundaries.
