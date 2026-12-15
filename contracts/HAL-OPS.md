# HAL-OPS · Ownership and recovery

HAL-01, HAL-07 · Draft 0.1.0

An observer may read state and report health. It cannot register competing shortcuts, launch login items, focus, move or close windows, change power settings or request credentials. Record connection changes, operation class, timing and coarse outcomes. Exclude window titles, typed content, arguments containing personal data and raw process inventories.

Bound every request and the number in flight. Coalesce bursts and reconnect with bounded backoff. A stalled backend must leave the UI responsive and a stale view clearly identified. Distinguish a client deadline from cancellation inside the backend.

For each handoff, record current owner, replacement, how to stop it and how to restore the prior owner. Test a missing backend, flood of events, denied permissions and a terminated observer. Verify the existing shortcuts and rail survive independently.
