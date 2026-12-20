# Five native meters in the current bar

The original bar stays in place. Halcyon supplies the numbers for **CPU, RAM, disk, battery and clock**. Workspaces, clicks, keyboard shortcuts and every other item keep their existing owners. The only visible difference you should expect is CPU tracking short bursts on the last sample interval.

## Check or end the trial

From the Halcyon checkout, run `tools/meters.sh status`. Each reading says **Halcyon**, **Original** or **Changed**. The count should advance every two seconds while the bar is visible. The reported age covers the shared callback. Disk, battery and time have slower schedules.

**Restore the originals now** with `tools/meters.sh stop`. The command checks the callbacks and timers after restoring them. The old scripts repaint at their normal intervals, up to 30 seconds. Running stop again is safe.

| Command | Effect |
| --- | --- |
| `tools/meters.sh sample` | Read the five sensors without contacting the bar |
| `tools/meters.sh status --json` | Read the five bar items and latest callback status |
| `tools/meters.sh start 15` | Opt into 15 minutes on the matching bar. Accepts 1–240 minutes, default 240 |
| `tools/meters.sh stop` | Restore only the callbacks Halcyon still owns |
| `tools/verify-meters.sh` | Build, test with fake replies and disposable children, run both sanitizers and check the binary. No live bar access |

The first visible callback at or after the deadline restores the originals. If the bar is hidden or asleep, the callback can run later. The trial also ends when the normal configuration loads again. Starting a second trial while the first owns the items is refused. Nothing installs at login.

**If updates stop**, use `status` and then `stop`. A missing item or an outside edit can prevent full verification. Check the reported sources before doing anything else. The helper leaves outside changes alone. A missing callback executable, a stopped bar or a changed SketchyBar installation can prevent automatic restoration. The normal on-disk bar configuration still points to the five original scripts. Avoid updating the vendor during a trial.

## What changed

| Item | Native measurement | Schedule while visible |
| --- | --- | --- |
| CPU | Busy fraction of Mach host tick deltas across cores. A cold read samples for 200 ms. The old script summed process CPU estimates | 2 s |
| RAM | Complement of the memory pressure headroom percentage, applied to physical GiB. This estimates pressure. Allocated memory is a separate measure | 2 s |
| Disk | Startup APFS shared capacity used and whole decimal GB available | Alternating 6 and 4 s under regular delivery |
| Battery | Internal battery percentage, power source and reported adapter capacity. Adapter watts can appear while charging is paused | 30 s, wake and power changes |
| Clock | Local weekday, month, day and 12-hour time | Next minute boundary or 30 s, plus wake |

The [sensor code](../../../integrations/meters/Sensors.swift) also supplies the native preview. Only the [separate meter executable](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/apps/meters/Main.swift) links the live [bar adapter](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/integrations/sketchybar/Handoff.swift) among the user tools. The passive CLI, simulator and shadow window cannot switch items. The bar's existing [item timers](https://felixkratz.github.io/SketchyBar/config/items) and [event subscriptions](https://felixkratz.github.io/SketchyBar/config/events) drive the work. One routine callback replaces five schedules, from a nominal 76 to 30 invocations per visible minute, excluding events. That count does not measure CPU or energy savings.

## Safety and verification

- The adapter checks the local SketchyBar 2.24.0 executable by digest, the original script paths and timers, drawing, update policy, event masks and absence of click actions. It can query five fixed names and set only callback, timer, text and text color. Each CLI child has an 800 ms response deadline and 64 KiB limit.
- The handoff claims scripts with timers intact, verifies them, changes rates and labels, then waits for an independent callback. Restoration puts timers back before releasing scripts. A private lock serializes callbacks with stop. Each callback rechecks the trial ID and deadline. A partial write can require another restoration attempt. SketchyBar has no compare-and-swap against an unrelated concurrent edit.
- A private temporary copy of the helper survives a rebuild. The latest state uses at most 1 KiB, with counters, deadlines, trial identity and CPU ticks. Confirmed rollback removes the helper and clears state. An empty lock file can remain. A normal bar reload can leave a dormant copy until stop, the next start or temporary directory cleanup.
- [Handoff](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/meters/Bar.swift), [runtime](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/meters/Runtime.swift) and [transport](../../../tests/meters/Transport.swift) checks exercise all 20 interrupted takeover steps and nine release steps, an ignored write, malformed frames, stale callbacks, ownership changes, partial recovery, event cadence, bounds, symlink refusal and child cleanup. The wider headless command is `tools/verify-shadow.sh`.
- On the M5 with 16 GiB, macOS 26.6.2, Swift 6.3.3 and SDK 26.5, 20 cold reads were bracketed by original plugin runs with a private output sink. Disk, battery and clock text and colors matched 20/20. RAM matched 19/20 with a maximum difference of one percentage point. CPU matched 3/20 with the different time basis.
- To check CPU over comparable intervals, run `.build/check-meter-cpu --live` after `tools/verify-meters.sh`. This optional 40-second [check](../../../tests/bench/MeterCPU.swift) compares production host deltas to independently summed per-core deltas. It reads no windows, process list or bar state. Two runs of 20 two-second intervals each had median absolute differences of 0.24 and 0.27 percentage points, p95 of 0.42 in both and maxima of 0.47 and 0.50. The bar rounds to a whole percent.
- During the one-minute live check, 29 completed callbacks were observed before expiry. Independent queries confirmed the original scripts and timers returned, both displays retained 34-point item bounds and the five original files retained their hashes. A separate early stop took 47 ms including verification in one run. The original CPU script updated again. These checks used bar readback without capturing the screen. Physical power transitions, sleep and a long-term deployment remain unqualified.

[Owner scope and baseline](../../../deltas/HAL-DELTA-0005.md)
