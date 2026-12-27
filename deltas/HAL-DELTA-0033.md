# HAL-DELTA-0033 · D54 · Keyboard map owns WM shortcuts

- **Status:** applied

**Owner approval · 2026-12-18 Pacific**

Starting point `141d0f292043e3ac1920252e49b0a19c513cb491`, after [D53](HAL-DELTA-0032.md). D53 left one question open: should the WM keep its F13–F20 shortcuts for a profile without a keyboard map? The agent recommended removing them along with the chord names in the profile. The owner wanted a design that is straightforward and lasts, not a workaround. The owner approved the recommendation, its deployment and the merge.

This supersedes the F13–F20 transport in the pinned [Input contract](../contracts/HAL-INPUT.md) and [D51](HAL-DELTA-0030.md)'s provision that the historical chord names keep their route declarations for other profiles.

## Change

| Previously | Now |
| --- | --- |
| `profile.json` version 1 mapped retired chords such as `ctrl-alt-f13` to actions in `bindings` | Version 2 has no `bindings`. The profile describes the desktop and the [keyboard map](../profiles/README.md#keyboard) binds keys. |
| Without a keyboard map, the WM registered up to 64 Carbon hotkeys that only a remapper could send | The WM registers no hotkeys. Without enabled keyboard handling, workspaces switch from the bar. |
| Input could send only actions listed in `bindings`, plus four nudges | Input can send any action valid for the desktop. `workspace.N` and `send.N` need an assigned slot, and `app.firefox` needs `firefoxProfile`. |
| The guardian compared the worker's registered hotkey count with the profile | The worker reports that it is active. WM health no longer counts shortcuts. `tools/apps.sh status` shows displays for the WM and **keys + WM ready** for Input. |

[`DesktopProfile.routes`](../packages/profile/DesktopProfile.swift) lists the available actions, and the WM's [command vocabulary](../packages/wm/Controls.swift) must agree with it exactly. The [WM checks](../tests/wm/Profile.swift) enforce that, and the WM refuses to start if they disagree. The [keyboard checker](../tests/keyboard/main.swift) now validates a map against a real profile.

Only an enrolled profile's Input can connect to the WM. Installing a keyboard map does not enroll it. **Both Shift keys + Esc** still removes the enrollment, so WM shortcuts stop until `tools/apps.sh keyboard enable`.

## Migration

Version 1 profiles are refused with `Invalid profile · version`. There is no automatic conversion. To migrate, delete `bindings` and set `"version": 2`. Your keyboard map stays valid, because every action a version 1 profile could list is still available. A managed profile install now reads only the banks from the previously selected snapshot. A format change therefore no longer blocks replacing that snapshot.

Install the new profile, then update all apps straight away. The running apps cannot read a version 2 profile, and Input rereads the profile on wake and on device changes.

## Evidence and limits

At `4b06b2e`, in a separate checkout, all nine `tools/verify-*.sh` suites passed, as did `tools/verify-offline.sh`. The one exception was `tools/verify-activity.sh`, which failed once while release builds were loading the CPU and then passed three reruns. D54 does not touch Activity. A passing suite does not establish acceptance.

### Deployment · 2026-12-18 Pacific

- The private profile moved to version 2 by deleting its 56 bindings. A backup stays beside it in the ignored directory.
- The private keyboard map compiled against the new routes: 711 positions, 203 rules and 60 WM actions.
- `tools/apps.sh update all` stopped after Files. Its Input step waits for Input to link to the WM, and the running WM could not read the new profile.
- The bar, Settings and Capture were updated one at a time.
- The in-place WM update first runs the installed WM's login check, which failed for the same reason. The owner approved stopping the old WM login job, then `tools/apps.sh update wm` installed, checked and started the new one.
- WM shortcuts were unavailable from the Input update until the new WM started.
- Afterwards every app reported the new profile, Input reported **keys + WM ready** and the WM admitted keyboard requests. The installed WM imports no hotkey registration symbols.

The owner has not yet confirmed everyday typing, shortcuts or a new login.

### Open

The updater had no path for a profile format change. Both its Input gate and its WM pre-check assumed the running apps could read the newly selected profile. This deployment therefore needed a manual order:

1. Install the profile.
2. Update Files, Input, the bar, Settings and Capture.
3. Stop the WM login job.
4. Update the WM.

The owner then asked for a one-step path, added later on 2026-12-18. If the new build reports `Invalid profile · version` for the selected profile, `tools/apps.sh update all` now selects the edited private profile after its builds. It updates Input last, after the WM. It skips the old WM's login probe when that WM cannot read the selected profile, because the replacement probes before it starts. A single-app update still refuses an unreadable profile.
