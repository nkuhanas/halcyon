# Power, Clipboard and System · 2026-12-17 Pacific

[Control guide](../../phases/Services/README.md) · [Decision and limits](../../deltas/HAL-DELTA-0031.md)

## Method

The unit of comparison is the active login desktop. The before cohort contains the native WM pair, bar pair, Input pair and, when sleep prevention is enabled, the single labeled display helper. The after cohort contains the three native pairs. Input includes its key mapping guardian. Never add the guardian twice. Each pair of windows has 241 observations per window at a requested spacing of 250 ms, approximately two minutes total. A new PID, changed process birth, inactive input owner, missing rail or changed display hold invalidates a held comparison.

```sh
# Explicit, read-only. Use only the command matching the running desktop.
tools/profile-desktop.sh --live --keyboard      # six native processes
tools/profile-desktop.sh --live --legacy-awake  # earlier release with active helper
tools/profile-desktop.sh --live --native-awake  # new release, held, old helper absent
python3 -IB tests/bench/services.py --live-status
```

The sampler never toggles sleep, starts a predecessor or restarts the desktop. The legacy mode exists solely for measurements on an earlier installation. CPU percentages refer to one core. Child CPU covers reaped children. Memory uses the median of pointwise physical footprint sums per interval, with RSS separate. Differences can include unrelated UI work and different process lifetimes. The counters exclude WindowServer, Tailscale itself, apps in the startup policy, external terminals and any nonresident client. No power draw or causal speedup follows from these measurements.

## Isolated work

`tools/verify-services.sh` runs the [workload](../../../tests/services/Bench.swift) in release mode. An injected driver measures the policy for two held assertions. A recorded shape measures local exit-node status parsing. The history run inserts a distinct 1 KiB text item and projects up to 24 labels per turn. The private board run writes and reads eight synthetic paths on a uniquely named pasteboard. The framed request and reply use a nonblocking socket pair in one process. That last measurement excludes authentication and process startup.

The separate [installed status workload](../../../tests/bench/services.py) rejects an unsigned peer at both endpoints, then alternates two signed executables. Each invocation loads the profile and performs two authenticated read-only requests. It measures process creation through exit with four warmups and forty retained observations per client. No preview is requested. These are whole command timings, separate from the cached local request target.
