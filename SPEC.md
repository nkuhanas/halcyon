# HAL-SPEC-0001 · Halcyon

Draft 0.1.0 · P0.0 · Personal macOS desktop suite

## 1. Objective

Pressing a workspace key, opening a terminal and closing a floating dialog can happen within a fraction of a second. The latest explicit workspace choice should win. The rail should stay responsive, the new terminal should split the intended leaf and a late callback should never drag focus back. Halcyon should make that sequence observable and reproducible.

Start with an observer. Move one responsibility at a time from the existing desktop into a native application. The project can stop with AeroSpace as its permanent backend if replacing it does not improve measured behavior.

## 2. Authority and scope

Explicit owner direction governs the work. Within an accepted revision, apply accepted deltas, this specification, the phase specification and the registered contracts in that order. Resolve contradictions before claiming conformance. The [phase register](docs/phases/README.md) distinguishes proposals, actual tests and owner decisions.

The source of current behavior is the existing dotfiles repository under `macos/`. Keep its declarations authoritative until a specific migration transfers ownership. Never install a second copy of a shared configuration to make the scaffold self-contained.

The proposed target is a single-user macOS app with a local command-line interface. Public distribution, multi-user administration, a custom keyboard driver, native Spaces manipulation and a parallel terminal or network stack are out of scope.

## 3. Architecture

| Boundary | Proposed responsibility | Existing owner during observation |
| --- | --- | --- |
| Desktop core | Reduce ordered observations into immutable snapshots, track freshness and distinguish user intent from outcomes | Shell helpers and AeroSpace |
| Window adapter | Read topology, focused workspace and window identities through a bounded client and event subscription | AeroSpace |
| Rail and settings | Present the same state on each display and inspect recent decisions | SketchyBar and dotfiles |
| Actions | Route named commands with target identity and completion status | Karabiner, AeroSpace and existing helpers |
| Layout planner | Calculate local splits and restoration plans from prior geometry | Dwindle and solo helpers |
| Session integration | Invoke existing launch, streaming and capture workflows | Native tools and existing launchers |

Proposed implementation uses Swift, AppKit for display surfaces and SwiftUI for settings. Isolate blocking window access from rendering. Select XPC boundaries after measuring stalls and recovery. Treat shell and CLI invocations as fallible operations. A timeout does not cancel native Accessibility work already submitted.

An observation travels from a backend connection through input validation into a versioned snapshot. Consumers render the latest eligible snapshot. They do not independently ask the window manager to reconstruct it. A future command travels separately, with an explicit origin, target and result. Recheck identity and current intent after asynchronous work before committing an effect.

## 4. Behavioral requirements

| ID | Proposed invariant | Contract |
| --- | --- | --- |
| HAL-01 | Observation is read-only. Exactly one component issues mutations for a given operation at a time. | [OPS](contracts/HAL-OPS.md) |
| HAL-02 | A failed query cannot prove closure, emptiness or loss of a display. Results from an older connection or superseded query cannot overwrite newer state. | [STATE](contracts/HAL-STATE.md) |
| HAL-03 | Preserve both workspace banks, monitor fallback and the distinction between visible and focused. | [RAIL](contracts/HAL-RAIL.md) |
| HAL-04 | Newer explicit navigation wins over deferred restoration. Preserve the physical keyboard roles and app-specific exceptions. | [INPUT](contracts/HAL-INPUT.md) |
| HAL-05 | Insert locally, retain unrelated subtrees and restore solo siblings by identity. | [LAYOUT](contracts/HAL-LAYOUT.md) |
| HAL-06 | Closing, parking and restoring an app require fresh evidence for the exact owner. | [SESSION](contracts/HAL-SESSION.md) |
| HAL-07 | Diagnostics omit content and secrets. Service failures are bounded and the existing desktop remains recoverable. | [OPS](contracts/HAL-OPS.md) |

## 5. Data and permissions

Keep user-editable policy versioned. Keep window IDs, process details, live geometry, traces and machine-specific settings local. Never persist a window number as an identity across launches. The first observer should consume only the minimum structured fields from AeroSpace. A missing permission or backend should be visible as unavailable. No automatic escalation or changes to System Integrity Protection.

## 6. Migration

Begin with the [measured AeroSpace baseline](docs/runbooks/aerospace.md). Compare observations against that backend before exposing controls. Compare layout plans without applying them. During a future handoff, stop the previous writer, verify it stopped, then enable the successor. If recovery is needed, disable the successor first, resume the prior owner and take a fresh snapshot. Revalidate each display, keyboard role and application exception on the target Mac.

## 7. Decisions for review

- Is a read-only CLI sufficient for the first observation trial, or is a native inspector necessary?
- What minimum macOS version and hardware set must qualify? The current baseline covers one Apple Silicon Mac.
- Which event history, if any, may persist across restarts? Start with memory only.
- Which measured failures justify a replacement window manager? Compare continued upstream use, a maintained fork and an independent backend before committing.
- What constitutes an adequate soak period and acceptable latency under load? The initial samples are descriptive only.
