# P0.2 · Native workspace rail

Render one consistent desktop view on both displays.

**Planned** · Prior gate G0.1 · Review pending

## Scope

Prototype the rail in apps/macos against synthetic snapshots, then compare with SketchyBar. Start hidden. Keep click routing with the current owner until a coordinated switch.

## Qualification

Check both bank orientations, hot-plug, clamshell, notch clearance, stale collection, rapid navigation and delayed repaint. Compare power, disk, audio and network indicators to existing sources.

## Recovery

Hide the replacement and restore the existing SketchyBar service and its original geometry.

## Decision for review

Select which modules and interactions need parity before switching.

## Phase package

- [Contract bundle](02-contract-bundle.md)
- [Implementation report](03-implementation-report.md)
- [Delta register](04-delta-register.md)
- [Verification evidence](05-verification-evidence.md)
- [Gate decision](06-gate-decision.md)
