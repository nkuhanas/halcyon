# Halcyon profiles

The suite owns how desktop operations work. An owner chooses the desktop, which apps to route and how to present them. The [keyboard map](#keyboard) chooses which keys trigger which actions. The same signed executables must work with a different valid profile, without the original dotfiles checkout.

## Edit a profile

Edit `profiles/local/profile.json`. This directory is ignored before any personal files are written. Back it up privately. Avoid `git clean -x` in an active checkout. A clean clone has [a nonpersonal example](example.json) with eight slots and four meters. Copy that file into a new private directory only on first setup. Never replace an enrolled owner's file with the example.

```sh
tools/apps.sh profile check profiles/example.json  # validate only
tools/apps.sh profile check                        # validate the local source and selected adapters
tools/apps.sh profile install                      # select at next launch, no restart
tools/apps.sh status                               # compare selected and running versions
tools/apps.sh profile apply                        # explicitly refresh already-enrolled running apps
```

Check and publication use the Swift profile validator. They may compile that tool. Edits need no app build, signing prompt, new login job, privilege change or checkout at login. Apply replaces affected running sessions, so pause typing and use a local app first. It checks both signed readers before stopping either. Reapplying the current revision leaves the processes alone. Failed confirmation requires inspection. No alternate manager starts.

The application support directory `~/Library/Application Support/Halcyon/Profiles` contains a private, versioned snapshot and an atomic `active` pointer. The WM and bar bind at launch. Input resolves the selected profile on attachment, wake and preference notifications. Reopen Settings after switching profiles. The WM guardian and writer must agree on the exact revision. Editing the source never mutates that snapshot. Each installed revision remains private to the login user. Its hash is an integrity check, not protection from code running as that user. Keep credentials, service paths, shell commands and key material out of profiles.

## Version 2

A release that changes the format refuses the earlier profile with `Invalid profile · version`. Edit `profiles/local/profile.json` for the new format, then run `tools/apps.sh update all`. It builds everything first, selects the edited profile and then replaces each app, with Input last. The WM shortcuts pause only while the WM and Input restart.

| Field | Meaning |
| --- | --- |
| `version`, `id` | Version 2 and a stable lowercase identifier for preferences |
| `banks` | Two or three ordered lists, one to ten distinct slot numbers per list, 1–20 overall. The first bank follows the built-in display where present. Later banks follow the other displays from left to right. A missing display's bank folds onto the previous display. Banks after the first draw as one group when they share a display. The first bank always draws alone. The WM manages at most one display per bank. While WM homes are enrolled, banks can be regrouped only if every slot keeps its order, and the WM keeps every parked home. Any other change needs a separate migration. |
| WM actions | The profile has no shortcut list. Every action below is available, and only the [keyboard map](#keyboard) binds keys to them: `workspace.N` and `send.N` for assigned slots, `focus.SIDE`, `move.SIDE` and `nudge.SIDE` for left, right, up or down, `window.solo`, `window.fullscreen`, `window.float`, `window.close`, `app.ghostty`, `app.yazi`, `app.halcyon` for the `hal` screen, `app.obsidian`, and `app.firefox` when `firefoxProfile` is set. Without enabled keyboard handling, use the bar to switch workspaces. |
| `applicationHomes`, `floating`, `preserveOnClose` | Exact bundle ID to slot map, initial floating rules and additional close exclusions. A match never overrides lifetime checks, remote ownership or attention fences. |
| `pointers` | Optional ordered list of up to 16 distinct [mouse and trackpad rules](#mouse-and-trackpad). An empty list explicitly manages none. |
| `focusFollowsPointer` | Enables hover focus. After a close, prefer the visible survivor under the pointer once its new frame has been verified. Insertion uses its own pointer sample. |
| `cursorFollowsWorkspace` | Optional boolean. Defaults to false. Explicit navigation across monitors can keep the same fractional position. Local hover and closes leave the pointer still. Upgrade all profile readers with `tools/apps.sh update all` before adding the key to an older selected profile. |
| `ghosttyConfig`, `firefoxProfile` | `application` uses the terminal defaults. `xdg` explicitly selects `~/.config/ghostty/config.ghostty`. The Firefox route requires a unique selector name. Only its own selector database is used. |
| `theme` | `poimandres-storm`, `ivory` or `catppuccin-mocha`. The runtime choice is scoped to the profile ID and base palette. |
| `bar.left`, `bar.right` | Ordered unique module names among `cpu`, `memory`, `gpu`, `disk`, `volume`, `network`, `vpn`, `clip`, `sleep`, `battery` and `clock`. `clip` shows whether Capture is keeping a clip. The workspace rail stays bound to the WM's authenticated page. |
| `integrations` | `tailscale` permits the VPN module. `sleepMode` enables native sleep policy and assertion maintenance even with a hidden module. `loginApps` enables an optional data-only System plan. |

## System

Keep background app and network choices in `profiles/local/system.json`. Start with the structure of the [public fixture](system.example.json). Its names and domain are deliberately inert. Match `profile` to your active desktop ID. List one to eight unique app labels and bundle IDs. Set `hidden` to a boolean. Omit `network` entirely for local apps only. A network plan requires `tailscale` in the desktop profile, a lowercase exit DNS name and explicit booleans for accepted routes and LAN access. The plan accepts no executable path, arbitrary argument or credential.

```sh
tools/apps.sh system check profiles/system.example.json  # offline validation
tools/apps.sh system check                               # validate the private source
tools/apps.sh system install                             # bind to selected profile, skip this login
tools/apps.sh update bar                                 # load it into the enrolled bar
tools/apps.sh system status                              # read aggregate state, no previews
```

The checked plan is private to the user and profile ID. Staging records the current boot and login. The next bar start reads it. Only a new login runs the enabled actions automatically. Changing the plan requires staging it again. Turning off login actions in **Settings → System** persists for that profile, without disabling the bar or changing an active connection. See [migration, recovery and verification](../docs/phases/Services/README.md).

## File handlers

List the app that opens each document extension and URL scheme in `profiles/local/handlers.json`. Start with the structure of the [public fixture](handlers.example.json). Give each app's bundle ID once, with lowercase `extensions` without the dot and optional `schemes`. An extension or scheme belongs to one app. Web schemes such as `http` and `https` remain the browser choice and are refused.

```sh
tools/apps.sh files handlers check profiles/handlers.example.json  # read-only comparison
tools/apps.sh files handlers check                                 # the private plan
tools/apps.sh files handlers apply                                 # save prior handlers, apply and confirm
```

The plan lists extensions, not type identifiers. Each check uses the type macOS currently declares for the extension. Each listed app must declare that type. A broad or executable type is refused, including a macro-enabled Office document that macOS treats as executable. Apply changes nothing while any entry is unavailable or refused. Handlers that later drift, for example after a new app claims a type, show as `change` in the next check.

## Keyboard

Open **Clock → Halcyon Settings → Keyboard**. Search for an action or shortcut. Select two actions to swap their shortcuts, then **Apply changes**. For example, swapping two workspaces exchanges every alias for those actions, including their application exceptions. **Revert** drops the draft. **Profile defaults** prepares a reset that still needs Apply. The editor supports desktop and capture actions. Edit physical roles, device matches and app conditions in the private base map.

**Both Shift keys + Esc** disables keyboard remapping. Ordinary Mac keys work and pointer handling continues. WM shortcuts stop until you resume, and the bar still switches workspaces. The bypass removes the keyboard enrollment for this profile. To resume, run `tools/apps.sh keyboard enable` from the Halcyon checkout. If a key cannot reach the filter, use `tools/apps.sh keyboard bypass`. A stale enrollment, missing sender lookup, competing mapping or offline WM calls for a status check before trying again. Never run two keyboard remappers.

```sh
tools/apps.sh keyboard status    # service state, hardware counts, WM link and aggregate timings
tools/apps.sh keyboard check     # validate the private source with the installed signed reader
tools/apps.sh keyboard install   # stage the first map while keyboard handling is off
tools/apps.sh keyboard enable    # enable now and on future starts of the enrolled Input app
tools/apps.sh keyboard apply     # publish an edited base and wait for an enabled reader
tools/apps.sh keyboard bypass    # leave ordinary keys, keep the pointer service running
```

Use the command you need. These are separate operations. On first setup, enroll the [Input service](#installation-on-an-enrolled-desktop), install the current WM and select a compatible desktop profile first. A profile that needs no pointer rules can explicitly set `"pointers": []`. Keyboard handling needs the signed Input app's Accessibility grant and available sender identification. Input does not identify other remappers, but `keyboard status` counts keyboards whose map another app changed. BetterDisplay's media key remapping is one. Turn that off, then restart the Mac to clear the old map. This creates no additional login item and installs no system extension. Release held keys before applying an edit. The tap waits for tracked presses to clear before replacing its compiled rules.

### Map and storage

Use `profiles/local/keyboard.json`. The [portable example](keyboard.example.json) pairs with [the eight-slot desktop](example.json). It uses Caps plus 1–8 to navigate, Caps+Shift+1 or 2 to send, Caps+Space to float and Caps+Return for fullscreen. `Cmd+\`` opens the launcher and `Cmd+Tab` switches windows. It needs no external device or private helper. The installed owner's two-bank layout lives entirely in their private map.

- Version 1 accepts up to 256 KiB and 2,048 position entries. `devices` matches external keyboards by exact numeric vendor and product IDs. `normalize` maps sided modifier names before rule lookup. Built-in keyboards are eligible automatically. An unknown external device never acquires those rules. Each held position also records its attachment so detach can release just that sender.
- `applications` gives names to bundle IDs, prefix matches and constrained home-relative executable selectors. Rules are first-match in declaration order. Use `keys` for equivalent positions, `require` and `allow` for modifiers, `active` and `inactive` for layers, and `only` or `outside` for application groups. A wildcard catches keyboard positions only. Put specific exceptions first.
- `emit` selects one typed operation such as `hold.control`, `key.left`, `wm.workspace.2`, `capture.still`, `pass` or `block`. A forwarded or translated event can `add` sided flags. A `hold` rule can `add` one, which the app in front then receives as a key of its own, for example so that a game gets Option from the Alt layer's key. Chords of that layer keep working. [The compiler](../packages/keyboard/Map.swift) rejects unknown fields, arbitrary commands and unavailable desktop routes. It allows four direct WM nudges. [Physical positions](../packages/keyboard/Physical.swift) are independent of the character layout.
- Settings stores an action permutation under `~/Library/Application Support/Halcyon/Input/` tied to the profile ID and exact base digest. Changing any base bytes makes earlier swaps inapplicable. A concurrent edit must refresh. Back up the private checkout and those preferences separately. A deployment reads the installed copy, never the source checkout.
- The temporary HID mappings reserve F19 for Caps and F18 for built-in Globe. Eligible external keyboards reserve F16 for Print Screen. An external keyboard whose `normalize` moves the modifiers also sends them moved: the key of the Control layer as Command, and the key of the Alt layer as Control. Rules see the same keys either way. This needs a different result for each of the three keys on a side, or nothing moves. Hardware that emits those same codes independently can be ambiguous. An unavailable private lookup and a disconnected or unidentified device limit coverage.
- In a password field, macOS hides key presses from Input. Actions whose chord uses Command or Control, as the keyboard sends them, still work: Input registers exactly those chords with macOS while such a field is active, for the keyboard used last. macOS holds back chords of Option and Shift alone there, because they type characters. On an external keyboard whose modifiers move, the Alt layer therefore works, and the Control layer's key gives the field's own Command shortcuts, such as select all and paste. Input sees only those chords, never what is typed. Caps and Globe chords type their plain key there, and rules that `pass` or translate a key do not apply. `tools/apps.sh keyboard status` says when keys are hidden and how many chords were used that way. Do not test with secrets.
- The native `confirmRestart` action asks first, with Cancel selected. `pasteFiles` uses a one-use ticket from the installed Input client. `toggleSleep` requires `sleepMode` in the active desktop profile and a running bar. `toggleLaptopScreen` turns the built-in screen off while another display is connected, as described in [Services](../docs/phases/Services/README.md#laptop-screen). Old private hook copies are inert. The installer no longer publishes them.

The one-way Karabiner importer and its comparison checker were removed on 2026-12-18. The [last revision with them](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tools/keyboard_import.py) can rebuild the historical map.

[Live evidence and limitations](../deltas/HAL-DELTA-0030.md) · [Cost comparison](../docs/performance/keyboard/README.md)

## Mouse and trackpad

The pointer service acts on an exact **kind + vendor ID + product ID**. List your own devices only in the private profile. This synthetic example shows the shape of the optional field.

```json
{
  "pointers": [
    {
      "device": { "kind": "usbMouse", "vendor": 1234, "product": 5678 },
      "name": "Desk mouse",
      "tuning": { "speed": 40, "acceleration": 0, "reverseVertical": true }
    },
    {
      "device": { "kind": "builtInTrackpad", "vendor": 1234, "product": 5679 },
      "name": "Trackpad",
      "tuning": { "acceleration": 100, "reverseVertical": false }
    }
  ]
}
```

- Mouse rules use `usbMouse` or `bluetoothMouse`. Specify a speed of 1–100 and acceleration of 0–300, both in hundredths. Speed uses a reciprocal resolution scale. A value of 40 appears as 0.40. Vertical reversal affects wheel events on that device only. Horizontal motion, momentum and gestures pass through.
- A `builtInTrackpad` rule accepts acceleration only. Leave out speed and use `false` for reversal. Halcyon leaves the system gesture and natural scrolling preferences alone.
- Multiple identical services are ambiguous. Neither gets a new setting until a single match returns. Unmatched devices and events with unknown senders pass through. Readback may be unavailable even after macOS accepts a change. Access to private service data depends on the OS build.
- Device names are local display labels. The active attachment ID is ephemeral. No serial number, global pointer setting or keystroke stream is needed.

### Installation on an enrolled desktop

The native pointer service has its own login registration. Keyboard enrollment is separate. Check and apply the edited profile first. Keep a private copy of earlier settings. Quit the previous pointer utility and remove its startup entry before enabling Input. These commands never terminate a third-party app.

```sh
tools/apps.sh install settings   # first installation only
tools/apps.sh install input
tools/apps.sh input check        # signed, non-prompting permission check
tools/apps.sh input enable       # explicit one-writer login job and current session
tools/apps.sh input verify       # compare each configured rule with the active service
```

If wheel reversal is configured, enable the installed **Halcyon Input** once in **Privacy & Security → Accessibility**. A refused filter leaves scrolling unchanged. The service coalesces device changes, makes one follow-up check after enumeration settles and rechecks on wake. It does not detect other pointer utilities. Quit them first. After a crash use `tools/apps.sh input enable`. Use `tools/apps.sh repair input` for a damaged bundle or `tools/apps.sh update input` for a new build. Quit Settings before updating its bundle.

Open **Halcyon Settings** from the clock. Device changes stay in a draft until **Apply changes**. **Revert** drops the draft. **Retry Input** asks the running service to recheck saved values after an interrupted driver or permission check. It is unavailable during edits. **Profile defaults** resets the selected device in the draft. An applied change for a disconnected device waits for reconnection. For an independent check use `input verify` above. Its results follow rule order. The driver's acceleration and mouse resolution are checked separately from the wheel filter. The Settings confirmation uses the faster service property readback.

The editor saves private overrides under `~/Library/Application Support/Halcyon/Input/` keyed by profile and exact original rule. Changes to other devices leave that override applicable. A changed rule uses its new defaults. Concurrent saves check the prior revision. The editor never edits the checkout. Appearance and focus outline take effect immediately through their existing stores. The Workspaces page summarizes the installed profile. Activity shows up to 64 recent local entries.

## Qualification

`tools/verify-input.sh` runs offline policy, event, release and editor checks. It checks the independent example, simulates both modifier sides, exercises transport fences, draws six pages at two sizes in each of three palettes, compares debug with release and runs both sanitizers without starting an input service.

`tools/verify-wm.sh` tests a private temporary installation, malformed documents and mismatches, shuffled and folded slots, cross-bank dispatch, and all 83 historical emissions against independent evidence. `tools/verify-bar.sh` checks abbreviated and full rails, provider demand, theme rendering, lifetime checks and release tooling. Neither needs the local profile or active WM.
