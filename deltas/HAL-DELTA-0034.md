# HAL-DELTA-0034 · D55 · File handlers

- **Status:** applied

**Owner request · 2026-12-18 Pacific**

Starting point `11efd64449b37b44643895e1ff3cfa4ce06627e4`, after [D54](HAL-DELTA-0033.md). [D53](HAL-DELTA-0032.md) left file associations on the dotfiles runtime. The owner asked for them to move into Halcyon next, before the launcher.

## Change

| Previously | Now |
| --- | --- |
| A dotfiles table pinned each extension to a type identifier and applied it with `duti` | A [private plan](../profiles/README.md#file-handlers) lists extensions and URL schemes per bundle ID. Halcyon Files resolves the type macOS declares at each check |
| Only Settings could set one document type at a time | `tools/apps.sh files handlers check` and `apply` cover the whole plan |
| `duti` could assign any type | The plan uses the [Settings type guard](../apps/file-defaults/FileDefaults.swift). Broad and executable types are refused, as are web schemes |

Apply checks every entry before changing any. It saves the prior Launch Services handlers in `~/Library/Application Support/Halcyon/Files/`, applies each change with `NSWorkspace` and confirms the whole plan. Nothing is applied by an install or update.

## Migration

The owner's dotfiles table converts to 7 apps, 73 extensions and `mailto`. Its pinned identifiers were stale. On macOS 26, 33 of its 80 extensions resolve to system types rather than the identifiers it named, such as `org.matroska.mkv` instead of `io.iina.mkv`.

macOS 26 declares the 7 macro-enabled Office formats (`docm`, `dotm`, `xlsm`, `xltm`, `pptm`, `ppsm`, `potm`) as executable. The plan leaves them out. They still open with the handler the dotfiles table set. The dotfiles script stays in place under the ownership boundary and is no longer needed.

## Evidence

- `halcyon-files-check` decodes the public fixture and refuses a second version, unknown keys, shared extensions, a repeated app, `https`, upper case, a leading dot, a trailing newline, an invalid bundle ID and an empty entry. Removing the scheme or bundle guard fails the check.
- `tests/files_release.py` covers dispatch, a check-only run, an apply when the plan is already current (no backup) and an apply with changes (backup, then apply).
- A read-only check of the private plan against this Mac found 68 current and 6 to change. Shotcut had claimed `flac`, `flv`, `mkv`, `ts` and `wma` from IINA. LaTeXiT had claimed `svg` from Firefox.

## Deployment · 2026-12-18 Pacific

The owner approved updating Files and applying the plan. `tools/apps.sh update files` verified release `4d8ee2347e0f`. The installed app's check reported 68 current and 6 to change, matching the earlier read-only result. Apply saved the prior handlers to a private file (mode 600), changed the 6 entries and verified all 74. A second check reported 74 current and exited 0.

The folder row in `files status` still reads "another handler". This predates D55. [D49](HAL-DELTA-0028.md) found that macOS does not honor the `public.folder` preference naming Halcyon Files, and the saved handlers still contain that preference.
