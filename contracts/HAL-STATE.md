# HAL-STATE · Observations

HAL-02 · Draft 0.1.0

The [trace schema](schemas/observations-v1.schema.json) describes a synthetic, two-display trial. Its [connected example](examples/observations-v1.json) starts with no snapshot. Each observation carries a connection epoch and sequence. Sequence numbers are allocated before collection. Only a reconnect advances the epoch.

| Input | Effect |
| --- | --- |
| Complete snapshot in the current epoch with a newer sequence | Replace the full view. Mark it verified. |
| Timeout in the current epoch with a newer sequence | Advance the sequence and retain the last view as stale. With no view, remain unavailable. |
| Explicit reconnect to the next epoch | Discard the previous view, reset the sequence to zero and report unavailable. |
| Prior epoch, duplicate sequence or late completion | Ignore it without changing the current view or freshness. |

A complete snapshot includes the focused workspace, visible pair in bank order and occupied set. An empty occupied set is valid only after a successful complete observation. Focus must refer to a visible workspace. Occupancy is independent of visibility.

This fixture covers full queries. A later stream of partial focus updates will need a rule for merging them with occupancy updates before implementation. A timeout must never grant permission to close a window.
