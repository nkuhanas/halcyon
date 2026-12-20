# HAL-ADR-0002 · A native UI engine for the suite

**Engineering baseline · 2026-12-16 Pacific**
The owner requested a common engine and event bus under [D40](../../deltas/HAL-DELTA-0019.md). This records the implementation choice for internal use. Acceptance of the implementation and a public extension ABI remain separate decisions.

## What to build against

Build new native components against [HalcyonUI](../../packages/ui/Surface.swift) in Swift 6.3.3. An app owns its features. A component renders a small state projection, supplies accessible controls and emits typed local intent. A host chooses when it can appear and what authority the intent has. AppKit owns windows, text, accessibility and native event delivery. Core Animation can composite layers. Swift Observation tracks reads inside a view scope. Neither a visual frame loop nor a second retained scene tree is necessary to draw an idle clock or banner.

```text
Producer → typed observation / activity row → shared source → @MainActor model
                    ↑                                     ↘
       per-user invalidation hint                  projection via ViewScope
                                                            ↓
                                                native component / panel
                                                            ↓
                                         local intent → owner revalidation
```

A signal carries no data. The store or provider supplies facts. Each domain keeps its existing authority and recovery path. An observer cannot use the bus to grant focus, post input, terminate a process, toggle recording, change a workspace or supply arbitrary text to a trusted button. The WM writer stays independent of AppKit presentation.

## The Eventide translation

The reference was the owner's local Eventide Runtime, tree `f2c49c9408436a38ea5e52b9e5f3144048f19c6b564f9cd480a102f65ea478d7`, specifically `packages/UI/README.md`, the shared Scope, Graph, Scheduler, Present and Claims modules and `packages/Net/README.md`. This is a conceptual mapping. No Eventide source, runtime, private assets or packages are included.

| Eventide idea | Swift contract | Limit |
| --- | --- | --- |
| Scope owns lifetime | [ViewScope](../../packages/ui/Scope.swift) closes once, fences pending redraws and releases resources newest first | Explicitly close on unmount, also clean up on deinit. Capture owners weakly in rendering closures |
| State and derived values | The model is observable. Bind a pure, equatable projection. A dependency change schedules one latest-value update on the main queue | Re-read the active dependency set even when the rendered value is equal. No I/O in the projection |
| Style sheet and control kit | Profile-scoped HalcyonAppearance tokens resolve in PanelPalette, StatusRow, PanelButton, Paint, theme rows and the existing rail painter | Use semantic colors and both theme fixtures. The rail keeps its measured partial-damage path |
| Claims and input | [SurfacePanel](../../packages/ui/Surface.swift) fixes host policy. The host owns the frame. Buttons own release tracking. The authority owns effects | No global property-claims registry. A changed target, generation or lifetime invalidates the old press |
| Presentation queue | [PresentationLane](../../packages/ui/Presentation.swift) has one visible slot, bounded waiting, a key, host-local tickets, first terminal result and continuous-clock deadlines | Delay, replace, withdraw or explicitly refuse overflow. No modal stack until a feature requires one |
| Screen layout and review | Point-based geometry with explicit display bounds and cutout. Deterministic fixture images in both palettes | No global virtual canvas. Render real AppKit views. Offscreen checks cannot establish physical presentation cadence |
| Event, stream and request | [HalcyonEvents](../../packages/events/Events.swift) wakes a typed read model. Loss-sensitive history uses a sequence and store identity. Rapid state uses a current value | Preserve the authenticated WM stream and control-specific locks. Never turn a notification into a command |

## One reusable pattern

```swift
// Inside a @MainActor view, with a scope retained by this mount.
scope.bind({ model.visibleItem }) { [weak self] item in
    guard let self else { return }
    row.show(item, palette: palette)
}
scope.onClose { [weak button] in button?.actionBlock = nil }
// On teardown, including display loss and explicit dismissal
scope.close()
```

Use one model per presentation context. Pass values and callbacks to reusable views. A child must not rediscover the process list, poll files, open sockets or fetch a live profile. Use one provider subscription above the views. Keep effects in the host. A new surface should expose a deterministic state fixture before it gets a production route.

| Role | Can take keys | Pointer | Host |
| --- | --- | --- | --- |
| Rail | No | Armed after verification | Per-display status surface |
| Popover | No | Armed after mounting | Settings, process inspector, Activity |
| Notice | No | Passes through | One brief warning on the primary rail |
| [Decoration](../../deltas/HAL-DELTA-0020.md) | No | Passes through | WM-owned strips above an unobstructed target or behind its overlapping neighbors |
| Transient | No | Local controls and drag | Capture timer and result |
| Prompt and selection | Only during explicit interaction | Local | Capture mode, permission and region UI |

All seven roles are nonactivating and cannot become main. An ordinary document or settings window has a different lifetime. Use a normal AppKit window and host SwiftUI where native forms or lists justify it. A palette entry or application component cannot promote itself to a key window. Keep animation inside stable hit geometry. No transition is allowed to extend authority, mask a stale receipt or delay teardown. Support reduced motion when adding motion. Current controls use immediate state changes.

## Why this boundary

A shared toolkit prevents the same panel levels, event handling, lifetime and theme bugs recurring in every app. Putting the entire UI into one process would couple the rail to media codecs, permission dialogs and the WM failure domain. A rendered tree sent over IPC would also need a trust model for labels and actions. Keep the small Swift packages linked into each host, keep payloads typed and choose each host according to its failure characteristics. Reusing AppKit leaves focus and accessibility integration tractable while allowing custom drawing for the few measured hot paths.

The cost is maintaining consistent semantics across native controls and manually drawn regions. Drawn components need explicit accessibility, layout and hit testing. The qualification surface includes deterministic pixel comparisons, stale releases, timeouts, redaction and teardown. SwiftUI-only form composition remains an option under the same view-model contract. A generic layout DSL, scripting VM, GPU renderer, animation graph and third-party widget transport each need their own measured requirement. Agent widgets should eventually use bounded declarative content, scoped actions and expiry. There is no untrusted render path here.

[Operator guide and synthetic previews](../phases/SuiteUI/README.md) · [Qualification](../../tools/verify-ui.sh) · [Measurements](../performance/ui-capture/README.md)
