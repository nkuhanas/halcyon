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

The application support directory `~/Library/Application Support/Halcyon/Profiles` contains a private, versioned snapshot and an atomic `active` pointer. Each app binds once at launch. The WM guardian and writer must agree on the exact revision. Editing the source never mutates that snapshot. Each installed revision remains private to the login user. Its hash is an integrity check, not protection from code running as that user. Keep credentials, service paths, shell commands and key material out of profiles.

## Version 1

| Field | Meaning |
| --- | --- |
| `version`, `id` | Version 1 and a stable lowercase identifier for preferences |
| `banks` | Two ordered lists, one to ten distinct slot numbers per list, 1–20 overall. The first bank follows the built-in display where present. With one display the selected bank is drawn. The migration importer supports the original two ten-slot banks only. A registered WM cannot switch bank definitions until a separate migration can preserve every parked home. |
| `bindings` | Qualified transport names to registered actions. Modifier groups are `ctrl-alt`, `ctrl-alt-shift`, `ctrl-alt-cmd`, `ctrl-alt-cmd-shift`, `ctrl-cmd`, `ctrl-cmd-shift`, `alt-cmd` and `alt-cmd-shift` followed by `-f13` through `-f20`. Missing entries register nothing. Physical positions, device normalization and application exceptions remain with Karabiner. |
| Actions | `workspace.N`, `send.N` for assigned slots, `focus.SIDE` and `move.SIDE` for left, right, up or down, `window.solo`, `window.fullscreen`, `window.float`, `window.close` and `app.ghostty`, `app.yazi`, `app.firefox`, `app.obsidian` |
| `applicationHomes`, `floating`, `preserveOnClose` | Exact bundle ID to slot map, initial floating rules and additional close exclusions. A match never overrides lifetime checks, remote ownership or attention fences. |
| `focusFollowsPointer` | Enables hover focus. After a close, prefer the visible survivor under the pointer once its new frame has been verified. Insertion uses its own pointer sample. |
| `cursorFollowsWorkspace` | Optional boolean. Defaults to false. Explicit navigation across monitors can keep the same fractional position. Local hover and closes leave the pointer still. Upgrade all profile readers with `tools/apps.sh update all` before adding the key to an older selected profile. |
| `ghosttyConfig`, `firefoxProfile` | `application` uses the terminal defaults. `xdg` explicitly selects `~/.config/ghostty/config.ghostty`. The Firefox route requires a unique selector name. Only its own selector database is used. |
| `theme` | `poimandres-storm`, `ivory` or `catppuccin-mocha`. The runtime choice is scoped to the profile ID and base palette. |
| `bar.left`, `bar.right` | Ordered unique module names among `cpu`, `memory`, `gpu`, `disk`, `volume`, `network`, `vpn`, `sleep`, `battery` and `clock`. The workspace rail stays bound to the WM's authenticated page. |
| `integrations` | `tailscale` permits the VPN module. `sleepMode` enables the sleep module and existing login assertion maintenance even when hidden. `loginApps` selects the original one-shot startup hook including Tailscale, so it also needs `tailscale`. |

The optional migration hooks are byte-pinned copies in `profiles/local/hooks/`. The sleep adapter checks `sleep-mode.sh`, and login checks `desktop-startup.sh` and `start-tailscale.sh`. Only those qualified bytes are allowed. A profile cannot supply executable paths or commands. A clean profile can omit all three. Their behavior still depends on the named third-party tools. The native login invocation never runs the former Finder automation. Forward ports should extract reusable behavior into typed adapters and leave choices in the profile.

## Qualification

`tools/verify-wm.sh` tests a private temporary installation, malformed documents and mismatches, shuffled and folded slots, cross-bank dispatch, and all 83 historical emissions against independent evidence. `tools/verify-bar.sh` checks abbreviated and full rails, provider demand, theme rendering, lifetime checks and release tooling. Neither needs the local profile or active WM.
