# HAL-DELTA-0006 · D27 · Native status bar

- **Status:** superseded by `deltas/HAL-DELTA-0007.md`

**Owner direction, 2026-12-15** · Continue the incremental replacement until Halcyon draws the entire bar. The starting revision is `849bc17fb1ae28fde2a75c41bbe23bb05e3937ae`. This expands the [five-item trial](HAL-DELTA-0005.md) to a reversible handoff of presentation on the current desktop. It makes no acceptance decision on earlier review branches.

**Implementation scope** · Use Halcyon's Swift panels, meters, workspace buttons and owner-operated controls. End any verified D26 trial before hiding the original bar. Preserve workspace publication and the existing sleep callback while hidden. Restore visibility and the original timing policy on stop, timeout or detected failure. Choosing a manually launched session lasting at most this login by default is an implementation decision. See [controls, limitations and evidence](../docs/phases/Bar/README.md).

**Unchanged boundaries** · [R1-D01](../docs/phases/R1/04-delta-register.md) continues to govern passive sources. [D24](HAL-DELTA-0003.md) stands. AeroSpace remains the sole live WM. Handing off the visible bar does not authorize a permanent deployment, vendor retirement, independent WM commands, new agent capabilities, new global bindings, permissions, dotfile changes or login services. No automated desktop actions exercise the owner's controls.
