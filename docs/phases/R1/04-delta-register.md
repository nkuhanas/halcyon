# R1 deltas and owner dispositions

[Authorization](01-phase-specification.md) · [Read contract](02-contract-bundle.md) · [Evidence](05-verification-evidence.md)

## R1-D01 · Passive reads only · Accepted

[HAL-DELTA-0002](../../../deltas/README.md) applies to R1b, R1c, R1d and the read requirements at `867219ae02eb2870ac1f65c76fb5cb45ab0dad0c`. The change landed in [4cf9768](https://github.com/nkuhanas/halcyon/commit/4cf9768cacd99693b1e8b452114205e33d9975a5).

**Owner decision on 2026-12-14 Pacific, 2026-12-15 UTC.** “Keep all production reads passive. Accept incomplete membership until the WM provides a side-effect-free query.” This supersedes the full inventory assumption in the [G0.T roadmap](../G0.T/roadmap.md). The earlier owner authorizations for Swift, R1a–d and observation stand. No other new authority follows. This is an in-flight decision after revision `2145861`. It does not imply review or acceptance of that commit or R1.

### Why the boundary moved

Inspection of AeroSpace **0.22.1-Beta**, pinned source `381b3e2b6436024636138a3df11d2922860b1830`, found that the names of its inspection commands do not suffice to classify their effects.

- The [server](https://github.com/nikitabobko/AeroSpace/blob/381b3e2b6436024636138a3df11d2922860b1830/Sources/AppBundle/server.swift#L62-L105) handles subscriptions before command execution. Ordinary parsed commands, including the three list commands in the first R1 build, run through `runLightSession`. In that [implementation](https://github.com/nikitabobko/AeroSpace/blob/381b3e2b6436024636138a3df11d2922860b1830/Sources/AppBundle/layout/refresh.swift#L61-L90), model refresh surrounds command execution. Workspace layout, potential native focus synchronization and a further refresh follow. The [socket event](https://github.com/nikitabobko/AeroSpace/blob/381b3e2b6436024636138a3df11d2922860b1830/Sources/Common/util/commonUtil.swift) does not qualify for its focus-follows-mouse exception.
- The [version request](https://github.com/nikitabobko/AeroSpace/blob/381b3e2b6436024636138a3df11d2922860b1830/Sources/Cli/_main.swift#L27-L44) sends an empty argument vector. The [parser](https://github.com/nikitabobko/AeroSpace/blob/381b3e2b6436024636138a3df11d2922860b1830/Sources/Common/cmdArgs/parseCmdArgs.swift#L1-L12) rejects it before the command body. The server returns version metadata on the error response. This checks reported version and connectivity. It cannot distinguish an enabled server from every disabled state.
- The [subscription handler](https://github.com/nikitabobko/AeroSpace/blob/381b3e2b6436024636138a3df11d2922860b1830/Sources/AppBundle/subscriptions.swift) registers a subscriber, sends initial focus records and waits. There is no initial list of all windows or resumable [event history](https://github.com/nikitabobko/AeroSpace/blob/381b3e2b6436024636138a3df11d2922860b1830/Sources/AppBundle/model/ServerEvent.swift). A focus alias can be [opaque](https://github.com/nikitabobko/AeroSpace/blob/381b3e2b6436024636138a3df11d2922860b1830/Sources/Common/model/OpaqueWindowId.swift).

The earlier build at `0458150c26884bd5332e373df2bd7c50797c0ea4` ran version, list and subscription inspections on the live provider before this finding. A bracketed check matched all 20 owner slots. No direct WM control command was sent. No desktop effect was established as caused by the inspections. Transient vendor layout or activation cannot be excluded. **Do not run those revisions or the historical live P0/G0.T labs against the active desktop.** The old idle series was stopped before its third window completed. Prior performance, parity and cleanup results do not qualify the replacement.

### Replacement and impact

The shipping [launch table](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/integrations/aerospace/Launch.swift) contains just two fixed vectors, independently checked against a [neutral fixture](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/fixtures/aerospace-read-profile.json). This holds for cold requests, shared observation, watch invalidation, retries and `--fresh`. No direct wire command, environment override, alternate backend selector or opt-in bypass exists. The [live qualification runner](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/bench/production.py) uses the same passive boundary for its independent reference.

Cross-check active displays with Core Graphics. Compare current workspace evidence to two existing read-only publications of the [rail](../../discovery/P0-01-behavior.md#b05--shell-and-signals). They are independent, can be missing or old and do not identify every window. Keep counts in `reportedOccupied` and at most one candidate in `reportedWindows`. Mark uncertain reports partial, stale or conflicting. Never convert an absent file or unmatched alias into zero windows. A later complete source must satisfy the original identity and coverage gates against an independent reference. No production writer may rely on the reports.

A reliable side-effect-free snapshot with provider epoch, membership, identity, synchronization point and changes since that point is now a concrete requirement for backend selection. A qualified upstream extension or maintained WM derivative could provide it. Keep the eventual S3–S4 direction. No source change to AeroSpace, SketchyBar or the dotfiles was made. Migrating away from the rail requires replacing or explicitly retiring its evidence first.

## Compatibility and recovery

Retire every earlier read client and session before testing a new build. Keep older revisions for source comparison only. Clients must check `completeMembership`, inspect each field's age, and tolerate missing projected rows. Consumers that need a complete inventory should stop with an explicit coverage failure. The [qualification matrix](05-verification-evidence.md) records the new evidence. If a vendor change or observation issue invalidates the checks, close Halcyon and use the existing desktop independently. Never roll back to commands that may change layout or focus.
