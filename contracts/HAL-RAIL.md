# HAL-RAIL · Workspaces and displays

HAL-03 · Draft 0.1.0

Preserve workspaces 1–10 on the built-in display and 11–20 on the selected external display when docked. Use the existing monitor registry and stable screen identity. Horizontal placement and the macOS main-display setting cannot decide bank ownership. With only one screen both banks remain reachable and the rail shows the active bank. Internal parking and solo workspaces do not receive buttons.

A focused button takes priority over visible, occupied and empty styling in that order. An empty workspace can be focused. Repaint focus from an event without waiting for slow polling. Retain verified topology and occupancy through failed collection and expose stale state.

Qualification covers reversed screen order, a missing external display, clamshell, empty focus, inactive occupancy, reconnect and a delayed refresh racing a click. Preserve the existing pill interactions and notch clearance until explicitly changed.
