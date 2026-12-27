# HAL-DELTA-0032 · D53 · Standalone suite

- **Status:** applied. Merged to `main` since the record below was written

**Owner direction · 2026-12-18 Pacific**

Starting point `cb6d1e03dd44679ff2e79714a683862aa4419993`. Removed sources stay readable at that revision. The change is implemented on `review/standalone`. It is not merged or installed, and the owner has not reviewed it.

## Owner direction

- Halcyon is standalone. It keeps no support code for runtimes it has already replaced.
- The owner gave destructive authorization to remove that code from Halcyon. Completed cutovers should already have been cleaned up in their own deltas.
- Keep the code that works with cutovers still outstanding on the companion dotfiles runtime:
  - remote sessions (`rw`, `rwork`, tmux)
  - the launcher
  - the Moonlight dev VM wrapper and its overlay: `--stream-start`, `--stream-end`, the stream HUD and the input owner file
  - ntfy
  - general file associations
  - the Yazi `--copy-files` companion
- Drop the Firefox PWAs without migration. Halcyon has no PWA code. D19 and the C18 inventory stay historical.
- Leave dead code in the companion dotfiles repository.

The owner left the remaining choices to the agent. The agent chose two:

- Remove the detection of other window managers, remappers and pointer utilities without a generic replacement.
- Reduce the WM guardian to its native login grant.

## Removed

| Area | Removed | Kept |
| --- | --- | --- |
| R1 observer | `halcyon`, `halcyon-check`, the AeroSpace 0.22.1 reader, the replay oracle, the R1 runners and benchmarks, `tools/verify.sh`, `tools/sanitize.sh` | Package graph and source guards in `tests/verify.py`, run by `tools/verify-offline.sh` with the archived R1 checks |
| Bar | The `halcyon-meters` adapter, the SketchyBar hide/restore double and color format, the earlier-trial lease state, the AeroSpace rail publication reader | Bar lease modes, meter reader checks, render parity |
| WM | The AeroSpace import, rehearsal, check, baseline, incumbent detection, shared stream refusal, pausable trial kinds, proof steps and passive preflight record | The login guardian, the interlock (`p`, `A`, `N` records), the F13–F20 Carbon transport for profiles without a keyboard map |
| Input | The Karabiner process scan, the LinearMouse launch watch, their `incumbent` and `conflict` states, the one-way Karabiner importer and comparison | The hardware lease collision guard, the stream owner, `--copy-files` |
| Samplers | SketchyBar, AeroSpace, LinearMouse, Karabiner and old display-helper cohorts, the Karabiner service sampler, the AppleScript copy comparison | `--cohort`, `--desktop`, `--input`, `--keyboard` and `--native-awake`, all archived rows |

Activity still decodes the retired observer product and WM causes in older journal rows. Archived measurements, qualification images and hash-pinned records are unchanged. Documents that linked a removed source now link it at the starting point.

## Compatibility

- Install the WM as one bundle. The guardian and worker exchange a smaller commission, so a guardian from an older build cannot start a newer worker.
- The interlock no longer reads the passive preflight record that only an AeroSpace import or trial wrote. If a crashed one left it behind, the WM refuses to start. Remove the stale WM lock file from the user temporary directory.
- A bar session file written before D28 no longer decodes. Remove that file from the same directory.
- Halcyon does not detect another window manager, remapper or pointer utility. Quit them before enabling Halcyon. Input no longer pauses for them, and `--keyboard-inspect` no longer reports `incumbent`.
- `tools/wm.sh` no longer has `check`, `rehearse` or `baseline`. `tools/profile-desktop.sh` accepts only `--input`, `--keyboard` and `--native-awake`.

## Evidence and limits

Offline evidence only. The nine top-level `tools/verify-*.sh` suites passed on the starting point. In a separate checkout at `ccbfec2`, eight passed, as did `tools/verify-offline.sh`, which replaces `tools/verify.sh`. `tools/verify-files.sh` failed on the removed observer target. It passed at `62a5a32` after the fix. Bar render hashes matched before and after the publication reader was removed. A passing suite does not establish acceptance.

No signed app was rebuilt, updated or restarted. No login, Moonlight stream, keyboard map change or live measurement was attempted. The first update of each signed app after this change still needs owner observation.

## Open question

The WM still registers its F13–F20 Carbon shortcuts when the installed profile has no keyboard map. The portable example uses that path. Removing it would make Input enrollment mandatory for WM shortcuts. The installers' route check would need to change too. This is a separate owner decision.

[D54](HAL-DELTA-0033.md) resolved this on 2026-12-18.

## Rollback

Reinstall the signed apps from the starting point with the shared release path. No private profile, preference or journal format changed, apart from the session and lock records above.
