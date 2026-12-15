# Native shell and agent-created surfaces

[Control model](P0-04-control.md) · [Current module contracts](P0-01-behavior.md) · [Agent grant boundaries](P0-08-decisions.md)

**Recommendation.** Start with native components bound to a typed state projection. Let agents instantiate constrained, expiring compositions of those components. Defer a scripting decision until specific validated workflows cannot be expressed through the model. Treat the existing SketchyBar as a consumer during measurement so data collection and renderer replacement can be evaluated independently.

## Concrete fit test

[AppKit probe](probes/rail.swift) used the installed JetBrainsMono NF Medium and SemiBold faces, existing label sizes and item padding. Synthetic values follow `macos/sketchybar/sketchybarrc:17–143` and plugins. AppKit auxiliary top areas supplied the built-in budgets. Without a notch the estimate allocates half the screen to each side. Full date, 100 W AC indicator and a 100% battery are held constant for the right group.

| Content and side | Width in points | Remaining on laptop, 1512 pt | Remaining on external, 2560 pt |
| --- | ---: | ---: | ---: |
| Typical telemetry, ETH and VPN, left | 570 | 95 | 710 |
| Wide numeric readings and Wi-Fi + 32 ASCII characters, left | 883 | −218 | 397 |
| Percentage-only memory/disk and Wi-Fi type, left | 540 | 125 | 740 |
| Workspaces 1–10, sleep, power and clock, right | 588 | 74 | 692 |
| Workspaces 11–20 with same controls, right | 660 | 2 | 620 |
| Workspaces 11–20 using weekday and time, right | 598 | 64 | 682 |

The built-in screen reported 665/662 points either side of the notch. The 11–20 case on laptop represents after undocking. It was simulated without switching banks. These are text estimates with individual rounding, not screenshots or measured occupied pixels. They omit localization, glyph fallback variation, accessibility scaling, pointer targets and renderer-specific rounding. The [live geometry check](P0-05-feasibility.md) shows the current ordinary state fits. No claim that a long SSID was visible or clipped.

**Proposed order under pressure.** Keep the active bank's ten buttons, active/visible/occupied distinction, remote input owner and recording warning. Elide raw SSID first, preserve wired/Wi-Fi and tunnel state separately, shorten the date, then collapse secondary numeric details into keyboard-accessible popovers. Keep full values and freshness in an inspector. Reserve margin on both sides, remeasure after locale, zoom and topology changes and avoid moving click targets underneath a held pointer. Never infer bank identity from display ordinals.

## Native strategy

| Surface | Native approach | Interaction contract |
| --- | --- | --- |
| Persistent rail per logical display | AppKit borderless nonactivating panel, layer-backed content, explicit safe rectangles, one inset negotiated with the WM | No activation while reading or clicking a workspace. Workspace action itself may change focus. Hide or adapt under native fullscreen according to policy |
| Workspace and tree view | Stable SwiftUI view IDs for settings, custom AppKit layout for dense rail, Core Animation layers for changing highlights | Show all empty positions, hidden stash excluded, freshness and pending target distinct. Focus event can paint before occupancy refresh |
| Controls and popovers | NSHostingView, NSPopover or child panel anchored to the invoking item | Dismiss on display loss. Click-out must not execute a control. Volume click, right-click and wheel keep their different meanings |
| Floating dashboard and context panel | NSPanel or NSWindow with keyboard mode opted in on purpose | A text field may need key status. Opening a passive status view must not silently become a keyboard session |
| HUD and transient feedback | Non-key, click-through panel for stream owner, operation status or warnings | Never take input, obscure system consent or claim visibility over every protected surface. Suppress distracting motion and respect lock |
| Command palette | Deliberately interactive panel with search over permitted descriptors and target choices | Explicit foreground lease. Escape dismisses. Restore previous focus only if intent, generation and original target still match |
| Agent operational widget | Host-selected template, trusted attribution chrome and revocation affordance | No activation on creation. Only bounded, predeclared interactions. Visible origin and expiry independent of agent text |

Evaluate [NSPanel](https://developer.apple.com/documentation/appkit/nspanel), [collection behavior](https://developer.apple.com/documentation/appkit/nswindow/collectionbehavior-swift.struct), [SwiftUI accessibility](https://developer.apple.com/documentation/swiftui/accessibility-fundamentals) and the [OmniWM panel](https://github.com/OmniNull/OmniWM/blob/ecc0cf6defba0c9b7140f6967ea82deefc6a2e9c/Sources/OmniWM/Core/Shell/ShellPopoutPanel.swift#L10-L32). Use SwiftUI to make configuration and simple views inspectable, AppKit for window ordering, responders, hit-testing and lifecycle, Core Animation for measured hot paths. Avoid a display-rate polling loop or a GPU renderer for ordinary labels. For keyboard users expose a deliberate palette path to every clickable function, AX labels, status beyond color, reduced motion, language-aware layout and high contrast. Focus availability matters as much as visual parity.

## Shared providers

- Give each metric a producer, units, quality, meaningful-change threshold, maximum age, error and energy cost. Maintain data demand centrally. No per-widget script launch. Compare the old scripts and a single provider delivering the same values into the old bar before attributing improvements to rendering.
- Use workspace subscription plus bounded full reads. Track topology, focus and occupancy separately. Use Core Audio listeners, power-source notifications and path changes for edges. Align clock updates, sample CPU/memory at a shared interval, back off expensive sensors and Tailscale, and reconcile after wake. Suspend samples with no subscribers unless needed for a previously authorized safety check.
- Preserve failure meaning. Unknown tunnel must not display a verified green lock. Last successful value needs an age. A sleep widget reads pure status. Changing sleep behavior requires its own registry action. Clamp wheel volume to device range and change two points relative to a fresh observation. Keep the same provider available to CLI and agents.

## Extensibility options

| Option | Strength | Cost and failure mode | Evidence needed |
| --- | --- | --- | --- |
| Native built-ins | Strong types, performance and accessibility control | Rebuild for new behavior | Establish parity and two operational components |
| Declarative restricted model | Inspectable, budgetable, easy agent creation | Limited novel visuals or transformations | Try a progress row, mini chart, resource list and two proposed actions. Record missing primitives |
| Embedded Luau, Lua or JavaScriptCore | Custom state, callbacks, timers and rich composition | VM binding, effects, CPU/memory, supply chain, re-entrancy and cleanup | Show a workflow impossible or awkward in the restricted model. Prove isolation, loop limits and recovery first |
| External process with a typed feed | Fault containment and language freedom | Identity, schema, backpressure and lifecycle. Arbitrary tools can bypass policy outside the broker | Only for an explicit trusted provider with measurable need |

[OmniFlex and OmniShell](P0-03-upstream.md) demonstrate separate callback admission and widget contexts, VM budgets, consent and command export. The [feedback-loop warning](https://github.com/OmniNull/OmniWM/blob/ecc0cf6defba0c9b7140f6967ea82deefc6a2e9c/website/src/content/docs/config/init-luau.md#L512-L526) is particularly useful. Measure causal depth across the entire dispatch chain and suppress reflection to the origin. No language or marketplace is selected.

## Proposed agent lifecycle

A widget request references an existing operation, allowed fields and a small template. For example, an agent monitoring a file handoff could request this **synthetic** object.

```json
{
  "template": "operationProgress.v1",
  "source": "op:q:o7",
  "fields": ["stage", "progress", "health"],
  "placement": "activityTray",
  "interactions": [{"button": "Cancel", "action": "operation.cancel", "target": "op:q:o7"}],
  "ttlSeconds": 300
}
```

1. Validate against a closed schema. Resolve owner, display, target, field grants, side effects, resource cost and placement. Reject arbitrary HTML, commands, URLs, shaders, file paths, raw scripts, system-alert imitation, invisible hit regions and authority prompts. A title cannot create a button.
2. Mint an attributed instance bound to principal, grant epoch, operation and lease. Host computes chrome and stop control. Suggested starting limits are three widgets per principal, eight total, 32 KiB per declaration, 64 nodes, four updates per second per widget coalesced to newest, two interactions and a 15-minute maximum lease before renewal. Bound total retained history, image bytes, subscriptions, layout cost and event-chain depth. These are test values, not measured capacities.
3. Render only fields the caller and the visible surface may disclose. Screen sharing or lock can require further redaction. A user pressing Cancel refers to precisely that operation. Intersect the interaction grant, visible target, current click context and owner policy at the moment of action. A click cannot promote an agent to administrator. Avoid circular updates by propagating a causal ID and allowing one user click to produce one bounded plan.
4. Pause hidden work. Reclaim on expiry, operation completion after a short grace, principal disconnect, owner dismissal, permission revocation, crash or reboot. Cancel timers, subscriptions, overlays, event monitors and dependent leases. Never silently pin a widget across sessions. A persisted recipe is an explicit owner choice and must be revalidated.
5. Qualify malformed views, long text, stale data, event floods, disappeared monitors, lock/unlock, unavailable fonts, leaked observers and an agent disconnecting mid-click. Assert return to the pre-test resource count, no hidden input sink and no subsequent actions from removed surfaces.
