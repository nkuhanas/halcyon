# Halcyon profiles

The suite owns how desktop operations work. An owner chooses which operations to bind, which apps to route and how to present them. The same signed executables must work with a different valid profile, without the original dotfiles checkout.

## Edit a profile

Edit `profiles/local/profile.json`. This directory is ignored before any personal files are written. Back it up privately. Avoid `git clean -x` in an active checkout. A clean clone has [a nonpersonal example](example.json) with eight slots, twelve routes and four meters. Copy that file into a new private directory only on first setup. Never replace an enrolled owner's file with the example.

```sh
tools/apps.sh profile check profiles/example.json  # validate only
tools/apps.sh profile check                        # validate the local source and selected adapters
tools/apps.sh profile install                      # select at next launch, no restart
tools/apps.sh status                               # compare selected and running versions
tools/apps.sh profile apply                        # explicitly refresh already-enrolled running apps
```

Check and publication use the Swift profile validator. They may compile that tool. Edits need no app build, signing prompt, new login job, privilege change or checkout at login. Apply replaces affected running sessions, so pause typing and use a local app first. It checks both signed readers before stopping either. Reapplying the current revision leaves the processes alone. Failed confirmation requires inspection. No alternate manager starts.

The application support directory `~/Library/Application Support/Halcyon/Profiles` contains a private, versioned snapshot and an atomic `active` pointer. The WM and bar bind at launch. Input resolves the selected profile on attachment, wake and preference notifications. Reopen Settings after switching profiles. The WM guardian and writer must agree on the exact revision. Editing the source never mutates that snapshot. Each installed revision remains private to the login user. Its hash is an integrity check, not protection from code running as that user. Keep credentials, service paths, shell commands and key material out of profiles.

## Version 1

| Field | Meaning |
| --- | --- |
| `version`, `id` | Version 1 and a stable lowercase identifier for preferences |
| `banks` | Two ordered lists, one to ten distinct slot numbers per list, 1–20 overall. The first bank follows the built-in display where present. With one display the selected bank is drawn. The migration importer supports the original two ten-slot banks only. A registered WM cannot switch bank definitions until a separate migration can preserve every parked home. |
| `bindings` | Qualified transport names to registered actions. Modifier groups are `ctrl-alt`, `ctrl-alt-shift`, `ctrl-alt-cmd`, `ctrl-alt-cmd-shift`, `ctrl-cmd`, `ctrl-cmd-shift`, `alt-cmd` and `alt-cmd-shift` followed by `-f13` through `-f20`. Missing entries register nothing. Physical positions, device normalization and application exceptions remain with Karabiner. |
| Actions | `workspace.N`, `send.N` for assigned slots, `focus.SIDE` and `move.SIDE` for left, right, up or down, `window.solo`, `window.fullscreen`, `window.float`, `window.close` and `app.ghostty`, `app.yazi`, `app.firefox`, `app.obsidian` |
| `applicationHomes`, `floating`, `preserveOnClose` | Exact bundle ID to slot map, initial floating rules and additional close exclusions. A match never overrides lifetime checks, remote ownership or attention fences. |
| `pointers` | Optional ordered list of up to 16 distinct [mouse and trackpad rules](#mouse-and-trackpad). An empty list explicitly manages none. |
| `focusFollowsPointer` | Enables hover focus. After a close, prefer the visible survivor under the pointer once its new frame has been verified. Insertion uses its own pointer sample. |
| `cursorFollowsWorkspace` | Optional boolean. Defaults to false. Explicit navigation across monitors can keep the same fractional position. Local hover and closes leave the pointer still. Upgrade all profile readers with `tools/apps.sh update all` before adding the key to an older selected profile. |
| `ghosttyConfig`, `firefoxProfile` | `application` uses the terminal defaults. `xdg` explicitly selects `~/.config/ghostty/config.ghostty`. The Firefox route requires a unique selector name. Only its own selector database is used. |
| `theme` | `poimandres-storm`, `ivory` or `catppuccin-mocha`. The runtime choice is scoped to the profile ID and base palette. |
| `bar.left`, `bar.right` | Ordered unique module names among `cpu`, `memory`, `gpu`, `disk`, `volume`, `network`, `vpn`, `sleep`, `battery` and `clock`. The workspace rail stays bound to the WM's authenticated page. |
| `integrations` | `tailscale` permits the VPN module. `sleepMode` enables the sleep module and existing login assertion maintenance even when hidden. `loginApps` selects the original one-shot startup hook including Tailscale, so it also needs `tailscale`. |

The optional migration hooks are byte-pinned copies in `profiles/local/hooks/`. The sleep adapter checks `sleep-mode.sh`, and login checks `desktop-startup.sh` and `start-tailscale.sh`. Only those qualified bytes are allowed. A profile cannot supply executable paths or commands. A clean profile can omit all three. Their behavior still depends on the named third-party tools. The native login invocation never runs the former Finder automation. Forward ports should extract reusable behavior into typed adapters and leave choices in the profile.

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

The native pointer profile uses the login hook without the old mouse utility. When migrating a profile with `loginApps`, update the private, byte-pinned startup copy along with `pointers`. Do not change Karabiner. Check and apply the edited profile first. Keep a private copy of earlier settings. Quit the previous pointer utility and remove its startup entry before enabling Input. These commands never terminate a third-party app.

```sh
tools/apps.sh install settings   # first installation only
tools/apps.sh install input
tools/apps.sh input check        # signed, non-prompting permission check
tools/apps.sh input enable       # explicit one-writer login job and current session
tools/apps.sh input verify       # compare each configured rule with the active service
```

If wheel reversal is configured, enable the installed **Halcyon Input** once in **Privacy & Security → Accessibility**. A refused filter leaves scrolling unchanged. The service coalesces device changes, makes one follow-up check after enumeration settles and rechecks on wake. It pauses for a competing LinearMouse process. After a crash use `tools/apps.sh input enable`. Use `tools/apps.sh repair input` for a damaged bundle or `tools/apps.sh update input` for a new build. Quit Settings before updating its bundle.

Open **Halcyon Settings** from the clock. Device changes stay in a draft until **Apply changes**. **Revert** drops the draft. **Retry Input** asks the running service to recheck saved values after an interrupted driver or permission check. It is unavailable during edits. **Profile defaults** resets the selected device in the draft. An applied change for a disconnected device waits for reconnection. For an independent check use `input verify` above. Its results follow rule order. The driver's acceleration and mouse resolution are checked separately from the wheel filter. The Settings confirmation uses the faster service property readback.

The editor saves private overrides under `~/Library/Application Support/Halcyon/Input/` keyed by profile and exact original rule. Changes to other devices leave that override applicable. A changed rule uses its new defaults. Concurrent saves check the prior revision. The editor never edits the checkout. Appearance and focus outline take effect immediately through their existing stores. The Workspaces page summarizes the installed profile. Activity shows up to 64 recent local entries.

## Qualification

`tools/verify-input.sh` runs offline policy, event, release and editor checks. It draws all four pages at two sizes in each palette, compares debug with release and runs both sanitizers without starting an input service.

`tools/verify-wm.sh` tests a private temporary installation, malformed documents and mismatches, shuffled and folded slots, cross-bank dispatch, and all 83 historical emissions against independent evidence. `tools/verify-bar.sh` checks abbreviated and full rails, provider demand, theme rendering, lifetime checks and release tooling. Neither needs the local profile or active WM.
