# HAL-DELTA-0005 · D26 · A temporary first replacement

- **Status:** superseded by `deltas/HAL-DELTA-0006.md`

**Owner direction, 2026-12-15** · Build and test Halcyon's CPU, RAM, disk, battery and clock readings, then temporarily switch those five items on the current bar with rollback. The starting tree is `2c1a3e28eeff203d3403529bde645c9e0ddaccaa`. This is permission for a bounded trial. It conveys no acceptance of that tree or permanent deployment.

The exception to [D25](HAL-DELTA-0004.md) covers only those five callbacks, refresh intervals, label text and label colors in the running SketchyBar. The original configuration remains authoritative on disk. Halcyon can read the five items to verify the handoff and restore them. [Trial and rollback](../docs/phases/Meters/README.md) describes the evidence, temporary state and limitations. The four-hour maximum is an implementation choice.

AeroSpace remains the sole WM. [R1-D01](../docs/phases/R1/04-delta-register.md) and [D24](HAL-DELTA-0003.md) stand. This grants no other desktop writes, background installation, agent actions, permission changes, workspace reads, restarts, bindings, or dotfile edits. Permanent adoption and the next item are separate decisions.

Implementation began with `b0b96f947fb5b7128d73a6b06797a15cccb2be02` and `d0d59d2f778697ef421595390799fa23ce58225f`. Find the decision record with `git log -1 --diff-filter=A --format=%H -- docs/deltas/HAL-DELTA-0005.md`.
