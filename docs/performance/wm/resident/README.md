# Resident window manager measurements

**Historical series.** The [native-only measurements](../cutover/README.md) follow the retirement of the standby processes. The hand-back paths below describe earlier builds. Current [recovery](../../../phases/WindowManager/README.md#recovery-without-working-shortcuts) stays inside Halcyon.

[Owner authorization D32](../../../../deltas/HAL-DELTA-0011.md) · [Controls and recovery](../../../phases/WindowManager/README.md) · [Earlier trials](../interactive/README.md) · [Revisions and executable digests](sources.json)

2026-12-15 Pacific, Apple M5, 16 GiB, macOS 26.6.2. Apple Swift 6.3.3, Swift 6 with complete strict concurrency, SwiftPM release, SDK 26.5. Preserve the original [G0.T budgets](../../../phases/G0.T/budgets.md). Live owner use, scripted effects on synthetic windows and code-path regressions answer different questions.

## First installed writer

The login job for `757dc1d` accepted a warm transfer with 11 matched windows, two displays and 56 shortcuts. The bar confirmed two native banks. This used the installed login context, not a logout. The compatibility process stayed paused until recovery.

[Two consecutive minutes](initial.jsonl), each 241 synchronized samples at nominal 4 Hz. The two durations were 60.822 s and 60.845 s. Unscripted desktop use, no idle or matching workload claim. Each cell gives minute one / minute two. CPU is percent of one core. The reaped-child column is additional CPU charged by the sampled parents. Wakeups are process counters. Footprint is the median of simultaneous sums.

| Processes | CPU | Reaped children | Physical MiB | Interrupts/s | Package-idle wakeups/s |
| --- | ---: | ---: | ---: | ---: | ---: |
| Native writer and guardian | 3.796 / 2.050 | 0 / 0 | 23.63 / 23.64 | 107.96 / 72.56 | 3.06 / 2.61 |
| Bar and supervisor | 0.862 / 0.608 | 0.620 / 0.612 | 19.50 / 19.50 | 3.37 / 2.70 | 0.12 / 0.05 |
| Four native processes | 4.657 / 2.658 | 0.620 / 0.612 | 43.24 / 43.17 | 111.33 / 75.26 | 3.17 / 2.66 |
| Paused AeroSpace, two mode subscriptions, watcher and its two children | 0.600 / 0.163 | 0.407 / 0.426 | 39.46 / 39.44 | 8.19 / 1.58 | 0.89 / 0.03 |
| All ten | 5.258 / 2.821 | 1.027 / 1.038 | 82.69 / 82.60 | 119.51 / 76.83 | 4.06 / 2.69 |

No bar restore machinery or SketchyBar runs in this cohort. The incremental cost of warm recovery is material. A genuine fresh login without the compatibility processes needs its own measurement. RSS, peak footprint, CPU, wakeups and time above 64 MiB are in the archive. These totals exclude application processes, WindowServer, Karabiner and system-wide energy. No projected savings for removing them.

### Automatic return

[Redacted terminal record](return.json). The launch receipt stopped at placement with `frameMismatch`. Seven of eight launch requests had verified placement. The unresolved operation was not counted as successful. The writer stopped. Recovery verified 12 of 12 affected windows, eight on later reads, in 677 ms. An independent mode check found AeroSpace enabled. The two native bars continued to run. That result proves neither why the window differed nor full application compatibility. No title, app ID or frame was retained. Later diagnostics distinguish visible position, visible size, both, parking and stream failures.

| First installed writer, successful operations only | Count | Median ms | p95 ms | Max ms |
| --- | ---: | ---: | ---: | ---: |
| Queue until serial execution | 261 | 0.151 | 11.696 | 242.908 |
| Receipt to frame-port submission | 206 with writes | 9.709 | 109.345 | 360.371 |
| Receipt to verified layout | 261 | 36.429 | 246.240 | 470.761 |
| First sight of new window to verified split | 6 | 108.085 | 150.081 | 150.081 |
| Hover entry to verified focus | 19 | 47.879 | 520.387 | 520.387 |

These are mixed actions, excluding physical key delivery and final presentation. Small-sample p95 can be the maximum. Queue and submission tails justify supersession. They do not establish a normalized dispatch pass. The final report covers a longer session than the two cost intervals.

## Latest-destination update

[Matched synthetic switch loops](switches.json) on separate clean checkouts. Each loop warms 20 commands, uses the 20 owner slots and two synthetic displays, and verifies the final selection and frame count. The first harness calls the original transaction path. The updated harness also passes through the single-slot inbox, per-window generation checks and outcome accounting. Every loop admitted and completed all requests. No AX, Carbon delivery, display effects or contention. One run per cohort, first then updated. Do not infer a causal desktop speedup from the small differences.

| Release | Windows | Requests | Planner p95 µs | Verified p50 / p95 / p99 / max µs |
| --- | ---: | ---: | ---: | ---: |
| `757dc1d` | 30 | 200 | 119.750 | 133.375 / 178.042 / 198.334 / 216.458 |
| `c06fd5c` | 30 | 200 | 42.000 | 65.917 / 67.625 / 71.417 / 74.375 |
| `757dc1d` | 30 | 5,000 | 51.375 | 58.583 / 73.375 / 89.958 / 106.500 |
| `c06fd5c` | 30 | 5,000 | 42.292 | 65.042 / 68.292 / 73.166 / 99.542 |
| `757dc1d` | 96 | 5,000 | 96.166 | 141.958 / 150.208 / 161.041 / 574.000 |
| `c06fd5c` | 96 | 5,000 | 94.208 | 155.333 / 160.583 / 171.292 / 186.958 |

The updated ordinary planner p95 is under 500 µs. The longer synthetic transaction median and the 96-window p95 increased. Additional safety work is acceptable here. Actual wait cancellation matters more than maximizing uncontended throughput.

[Navigation tests](../../../../tests/wm/Navigation.swift) exercise 120 cases across single and dual displays, six interruption boundaries, two starting slots and five final destinations. They include a second thread offering 10 during readback for 1, 10,000 selections coalesced to one pending destination, mid-write bursts, delayed application activation, floating geometry, close reconciliation, a dropped move and lost authority. Independent frame checks are retained for the final plan. No injected input. Manual confirmation of the last visible slot after rapid keypresses remains a separate check.

### Installation evidence

On the Mac the older launch agent returned ownership to AeroSpace before the replacement. With one display, the passive rehearsal and its separately launched controller agreed on ten matched windows. The new installed executable matched its seal and contained neither old button label. Its independent login preflight initially reported missing Accessibility even though Terminal could rehearse. An ad-hoc signature changes with the build. Recheck in the actual login job. The installer keeps the backup manager selected during a denied upgrade. No test here logs the owner out, injects shortcuts or exercises an unapproved desktop handoff.

## Two one-display returns

The [timeout](timeout.json) and [unsettled window](unsettled.json) receipts preserve two unsuccessful sessions. Each session had one built-in panel and 56 receivers. The tables use the last resident sample for the native WM and guard. Last intervals span a fraction of a session. They cannot substitute for the earlier synchronized whole-desktop measurements.

| Installed source | Matched windows | Selection requests | Superseded | Verified | Withheld | Verified returns | Return time |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `c06fd5c` | 8 | 5 | 2 | 2 | 1 | 8 of 8 | 340 ms |
| `7426ca7` | 12 | 66 | 3 | 51 | 12 | 8 of 10 | 646 ms |

| Source | WM + guard sample | CPU, % of one core | Median physical MiB | Package-idle wakeups/s | Verified switch median / p95 / max ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| `c06fd5c` | 14.303 s | 1.164 | 14.02 | 6.01 | 59.954 / 75.847 / 75.847 |
| `7426ca7` | 15.195 s | 2.803 | 17.33 | 0.53 | 46.934 / 115.456 / 301.534 |

The first stopped at `writeTimeout`. The second continued after eleven size-mismatch reversals, then stopped at `unsettledWindow`. The last return could not confirm two original identities. The incumbent was independently observed enabled. The second run recorded 84 deferrals, which can repeat for the same input. They are not 84 user requests. Two launches reached placement and one split verified 150.320 ms after first sight. The user reported a missed Caps+Return after closing Yazi. Process telemetry neither identifies the apps nor establishes whether a later physical chord reached a handler. The whole-desktop sampler discarded the interval when process ownership changed.

[Settlement switch loops](settlement-switches.json) use the same fixture schedule on `7426ca7`. Planner / verified synthetic p95 in µs was 44.708 / 70.542 for 200 ordinary switches, 99.292 / 150.042 for 5,000 ordinary switches and 111.416 / 188.334 for 5,000 at 96 windows. The longer ordinary run was slower than `c06fd5c`. All three completed. A synthetic comparison cannot attribute an application timeout to planner performance.

## Constrained splits and the floating layer

2026-12-16 Pacific, built-in display only. Same M5 and compiler. The first locally signed build sealed the same input as `7426ca7`. After the one-time owner grant, a different executable (`bf12a79`) passed the launch-job Accessibility check with the same certificate and designated requirement. No key material, certificate identifier, app titles or window IDs are included here.

### Interrupted session on `bf12a79`

[Failure receipt](signed-failure.json) · 8 imported windows, 56 receivers. The owner reported launching Yazi beside Discord on 10, then seeing Yazi on 3 with AeroSpace active. The last recorded launch reached placement. Halcyon observed `sizeMismatch`, stopped and verified the return of all nine targets in 133 ms. A separate check found AeroSpace enabled. The imported selection had been 3. A return to the backup layout is consistent with this report. The receipt cannot identify the failing window, prove its minimum size, or show that a Halcyon switch to 3 occurred.

- 77 navigation requests. 64 verified, 12 superseded, one coalesced, zero withheld. 83 deferrals could repeat for one request. Receipt to verified layout median / p95 / max was 40.057 / 327.248 / 1,221.942 ms. The longest wait before processing was 1,165.084 ms.
- 30 local launch requests, 13 submitted, 13 process matches, 12 placements and seven verified visible splits. The older counters do not classify the other 17 requests. The new code records the last reason for withholding a launch. An attempted input, an app starting and a completed split have separate counters.
- Among seven splits, median time from launch to candidate was 310.063 ms, from candidate to verified layout 106.256 ms, and from chord receipt to verified layout 434.620 ms (max 466.961 ms). Medians need not add. Seven reflows had median 65.534 ms and max 3,619.227 ms. A stream was present during the run. These figures include observation delays and exclude physical key delivery and visible presentation.
- Last aligned interval only, 14.197 seconds. WM plus guard used 4.146% of one core, 17.30 MiB median physical memory and 3.17 package-idle wakeups per second. The two-minute whole-suite run was interrupted and discarded.

### Corrective checks on `acc1050`

The [existing leaf fixture](../../../../tests/wm/SiblingFit.swift) failed at `087a141` with `sizeMismatch`. Its constraint is synthetic. At `acc1050`, 24 layouts passed across directions, folded and dual displays, uneven widths and a negative origin, including switches to 3 and back. Eight unsafe cuts stayed refused. Repair requires two stable observations and a new independently verified plan. The normal path retains equal halves. If a verified neighbor takes additional space, give the arriving tile the remainder. Below the minimum useful remainder, restore the old tile and keep the arrival floating. Never repeat the launch.

The [floating fixtures](../../../../tests/wm/Floating.swift) check 12 orders, preserved geometry, mask and home, stale lifetimes, refusal, supersession and independent readback. They do not establish how each application responds to AXRaise. The [launch fixtures](../../../../tests/wm/CloseLaunch.swift) exercise a key during navigation, the late empty receiver, 300 blocked observations, exact expiry, displacement, a stream and close-to-open paths.

[Release switch replay](fit-switches.json) in clean detached checkouts, 20 warmup switches per row. The first row is small and sensitive to system load. Each column gives planning / verified synthetic transaction p95 in µs. Each run completed every request.

| Windows | Switches | `bf12a79` | `acc1050` |
| ---: | ---: | ---: | ---: |
| 30 | 200 | 44.083 / 70.709 | 127.417 / 203.333 |
| 30 | 5,000 | 42.958 / 69.458 | 52.000 / 83.708 |
| 96 | 5,000 | 99.833 / 172.375 | 97.917 / 166.417 |

Both 30-window planning runs met the 500 µs p95 target. The ordinary synthetic transaction regressed in this pair. The larger p95 improved slightly. These loops replace desktop effects and do not measure a real split or float repair. Do not infer a general speedup.

### Native float placement and order

A direct resize followed by a send from workspace 1 to 2 lost its manual size in `9aceb4a`. The same fixture passes with `91d9ac1`. It covers folded and separate banks, a parked destination, an already visible workspace on a second panel, a negative origin and a return from 1× to 2×. The last manual frame survives on the same panel. A cross-display send uses the planner's size and offset conversion.

[Order replay](order-float.json) · clean detached release `9ba8c44`. Two tiles and a rotating front float. Each of 20 warmup and 2,000 measured pairs per row contains a correctly ordered stack and a stack with one tile above all floats. The second requires one order request per float, followed by a fresh synthetic cut in each case. Total across rows was 24,000 submitted and verified order requests, zero unconfirmed. Every pair retained the same selected tile and geometry.

| Floats | Ordered p50 / p95 / p99 / max µs | Repaired p50 / p95 / p99 / max µs | CPU µs per pair | End physical MiB |
| ---: | --- | --- | ---: | ---: |
| 1 | 5.000 / 7.000 / 10.667 / 96.875 | 11.792 / 17.250 / 26.417 / 125.250 | 19.327 | 2.17 |
| 3 | 3.583 / 5.084 / 5.208 / 11.542 | 17.708 / 25.167 / 25.459 / 28.000 | 23.023 | 2.50 |
| 8 | 4.166 / 4.333 / 4.417 / 24.291 | 49.667 / 51.167 / 55.458 / 74.833 | 54.719 | 2.78 |

Measured time includes projection, membership checks, order decisions, simulated changes and verification. Task counters cover the entire test process. The fixture advances logical time by 12 ms per confirmation without sleeping. The native path waits for independent observations and can be interrupted by user activity. These µs values exclude WindowServer, AX, the live observer and visual delivery. Larger stacks require more round trips. Real app behavior, interruption and visible convergence remain owner checks.

The same [workspace replay](order-switches.json) returned planner / synthetic transaction p95 of 42.083 / 67.458 µs for 200 ordinary switches, 42.167 / 67.750 µs for 5,000 and 100.166 / 172.917 µs for 5,000 at 96 windows. The spread relative to the preceding pair cautions against attributing changes in unrelated paths to float order.

## Reproduction

```sh
tools/verify-wm.sh
python3 -B tests/wm_resident.py
python3 -B tests/bench/wm.py
python3 -B tests/bench/wm.py --floating
# Only from an already active, owner-approved installed session
tools/profile-desktop.sh --live > "$TMPDIR/halcyon-desktop-cost.jsonl"
```

The first command checks debug, release, ASan, TSan, binary boundaries and isolated process faults. The archive verifier checks digests, aligned samples, rate sums, quantile bounds and failure accounting. A passing integrity check does not certify the failed run or any latency budget. Preserve the preceding [trial series](../README.md).

## 2026-12-16 · Last automatic hand-back

[Signed build 73132e8](sources.json) kept its login Accessibility grant across a changed executable with the same pinned signer and designated requirement. Its [final aggregate receipt](unconfirmed-close.json) covers one display, seven imported windows and **12/12** verified selections. Receipt to verified layout was 44.677 ms median, 100.704 ms p95 and maximum. Queue time was 0.162 ms median, 47.417 ms maximum. No launches, no hover repairs and no interrupted layout. The owner reported closing a development app. The receipt records `unconfirmedClose`, without app identity or evidence the close failed.

The last 15.290 s interval measured 1.464% of one core, 16.36 MiB median physical footprint, 71.09 interrupt wakeups/s and 5.23 package-idle wakeups/s for the guard and writer. It is a short active sample. The obsolete return routine verified 7/7 frames in 113 ms before enabling the predecessor. This incident motivated the one-way cutover. Preserve this failure in the archive. It cannot certify the replacement.
