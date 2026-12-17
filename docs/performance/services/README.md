# Power, Clipboard and System · 2026-12-17 Pacific

[Control guide](../../phases/Services/README.md) · [Decision and limits](../../deltas/HAL-DELTA-0031.md)

On the M5 MacBook Pro with 16 GiB and macOS 26.6.2, the suite replaced a separate display helper and the Yazi file publisher. Six resident processes now cover these functions alongside the existing WM and input work. Clipboard history remained off throughout the desktop measurements. Startup policy was staged without firing.

[Source and build identities](sources.json) · [Aggregate verifier](../../../tests/services_cost.py) · [Checksums](SHA256SUMS)

## Active display hold

| Group | Physical MiB | Peak physical MiB | RSS MiB | CPU % | Reaped CPU % | Interrupt wakes/s | Package idle wakes/s |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Before, all seven | 65.574 | 65.691 | 113.297 | 4.3267 | 0.4783 | 31.7887 | 4.5169 |
| After, all six | 51.238 | 51.331 | 145.055 | 4.1837 | 0.4699 | 31.5386 | 3.0946 |
| Retired helper only | 2.047 | 2.047 | 2.422 | 0 | 0 | 0 | 0 |
| Bar pair before | 29.478 | 29.533 | 43.000 | 0.4394 | 0.4783 | 2.4090 | 0.3825 |
| Bar pair after | 21.571 | 21.626 | 53.203 | 0.4776 | 0.4699 | 2.4430 | 0.3746 |
| Input pair before | 14.689 | 14.751 | 28.594 | 0.0014 | 0 | 0.0407 | 0 |
| Input pair after | 14.814 | 14.907 | 43.641 | 0.0011 | 0 | 0.0244 | 0 |
| WM pair before | 19.360 | 19.392 | 39.281 | 3.8859 | 0 | 29.3390 | 4.1344 |
| WM pair after | 14.861 | 14.954 | 48.203 | 3.7050 | 0 | 29.0712 | 2.7200 |

**Interpretation.** The retired helper measured 2.047 MiB. The total physical difference was 14.336 MiB, with 31.758 MiB more summed RSS on the new side. Bar and WM restarts reset their process lifetimes, and the WM accounts for most CPU time. The bar's own CPU increased by 0.0382 percentage points. The observations establish removal of a process. They cannot establish a 14 MiB steady-state saving, a change in battery life or an idle CPU improvement.

The [earlier normal sleep sample](before-normal.jsonl) measured 64.277 MiB across six processes. The owner enabled sleep prevention during development. The first [held sample during compilation](before-held-build.jsonl) measured 65.558 MiB across seven. Both are excluded from the matched comparison. The table uses [before](before-held.jsonl) and [after](after-held.jsonl) without a concurrent build. It uses the mean of the two interval medians for both memory columns and the maximum across intervals for peak. Launch cost at next login and sustained history-on cost remain unmeasured.

## File publication and signed control

| Operation | Median ms | p95 ms | Maximum ms |
| --- | ---: | ---: | ---: |
| Earlier private publisher | 150.904 | 156.930 | 158.522 |
| Swift private publisher | 8.096 | 8.395 | 8.804 |
| Paired difference, earlier minus Swift | 143.058 | 148.778 | 151.176 |
| Installed Input status | 22.765 | 27.551 | 38.423 |
| Installed Settings status | 19.683 | 23.391 | 25.401 |

Swift finished sooner in 40 of 40 [paired publisher tests](private-copy.jsonl). Both launched a new executable, wrote the same eight synthetic paths with Unicode and spaces, counted the resulting items and released a unique board. The [comparison](../../../tests/bench/private_copy.py) accepts the hash of one reviewed AppleScript, substitutes the private board and removes its keyboard invocation. Swift reads a NUL stream and exercises the same native publisher as Input. Neither side measures browser interaction, Yazi expansion, actual clipboard access, picker arming or authenticated IPC. The [signed trials](signed.jsonl) measure separate status commands. Their time cannot be added to the private timings to reconstruct a physical keypress.

## Installed recheck

After the [clipboard privacy correction](../../deltas/HAL-DELTA-0031.md#privacy-recheck), only Input was updated. Its [installed build](recheck.json) was checked with the same active hold, two displays and history off. Two new [one-minute intervals](recheck-held.jsonl) ran without a concurrent build. These samples stand separately from the first comparison.

| Group | Physical MiB | Peak physical MiB | RSS MiB | CPU % | Reaped CPU % | Interrupt wakes/s | Package idle wakes/s |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| All six | 51.035 | 53.222 | 144.523 | 4.2685 | 0.5376 | 30.8344 | 2.3281 |
| Bar pair | 20.704 | 22.985 | 51.227 | 0.4850 | 0.5376 | 2.3280 | 0.5291 |
| Input pair | 15.298 | 15.439 | 46.336 | 0.0002 | 0 | 0.0163 | 0 |
| WM pair | 15.032 | 15.048 | 46.984 | 3.7833 | 0 | 28.4901 | 1.7990 |

The [signed status recheck](recheck-signed.jsonl) measured 24.925 / 28.602 / 29.015 ms for Input and 21.034 / 24.022 / 24.942 ms for Settings (median / p95 / maximum, 40 retained calls each). Both endpoints again rejected the unenrolled local process. No live clipboard contents were requested. CPU and memory changes between these short windows include ordinary variation in desktop use.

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

| Isolated workload | Trials per run | Median µs | p95 µs | p99 µs | Maximum µs |
| --- | ---: | ---: | ---: | ---: | ---: |
| Two confirmed assertions, fake driver | 5,000 | 0.139 | 0.167 | 0.195 | 0.334 |
| Exit status projection, fixture | 2,000 | 1.500 | 1.584 | 1.653 | 9.792 |
| Insert and project recent history | 1,000 | 9.347 | 10.139 | 10.584 | 28.792 |
| Eight private URLs and readback | 200 | 451.430 | 468.958 | 479.472 | 535.125 |
| Status request and reply, socket pair | 1,000 | 20.305 | 21.111 | 24.292 | 63.750 |

These are means of nearest-rank percentiles and worst maxima over [three runs](isolated.jsonl), 24 warmups per operation per run. Short policy timings include measurement overhead. The history implementation sanitizes a preview once when adding an entry. It reuses that bounded text for later reads.

The separate [installed status workload](../../../tests/bench/services.py) rejects an unsigned peer at both endpoints, then alternates two signed executables. Each invocation loads the profile and performs two authenticated read-only requests. It measures process creation through exit with four warmups and forty retained observations per client. No preview is requested. These are whole command timings, separate from the cached local request target.

## Reproducing the comparison

From the suite checkout, use the path to the companion Git repository for `DOTFILES`. This is an offline comparison. A missing or changed predecessor fails the hash check. No legacy installation or service is needed.

```sh
tools/verify-services.sh
git -C "$DOTFILES" show 7b8a6402218fa1db3e644d3b09beaec4b312ae11:macos/yazi/copy-files-to-clipboard.applescript |
  python3 -IB tests/bench/private_copy.py --private-boards
python3 -B tests/services_cost.py
(cd docs/performance/services && shasum -a 256 -c SHA256SUMS)
```

The last two commands check only the stored evidence. For separate measurements on a running signed installation, `python3 -IB tests/bench/services.py --live-status` times the aggregate status clients. `tools/profile-desktop.sh --live --native-awake` measures the current cohort while the existing display hold is active. The historical `--legacy-awake` cohort requires its original live helper. Use the archived intervals for that comparison after migration. Do not re-enable an old service to regenerate a baseline.
