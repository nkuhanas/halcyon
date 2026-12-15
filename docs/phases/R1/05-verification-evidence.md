# R1 qualification · production paths and proof limits

[Build and demo](03-implementation-report.md) · [Contracts](02-contract-bundle.md) · [Measurements](performance.md) · [Graphical tests](graphics.md) · [Owner decision](06-gate-decision.md)

**Scope.** macOS 26.6.2 (25G83), Apple M5, 10 cores, 16 GiB unified memory, arm64, one active built-in display, battery power. 2026-12-15 UTC. This is the actual initial reference platform. No power assertion, login registration, display change, WM restart or permission grant. Real owner activity was possible throughout. The system was not a dedicated benchmark host. Requalify on the M5 Max/64 GiB before changing scale limits.

## Evidence index

- [Build and aggregate hashes](evidence/manifest.json). Both measured programs came from production source `fef346f3c559e20a0861a00f7075f8c4c14305f9`. Release binaries were copied to private scratch, then compared with the built products. Clean rebuilds can have different paths and ad hoc signatures. Use one matching build for both ends. Production graphs and the benchmark executables exclude the G0.T lab.
- [Live](evidence/live.jsonl) contains masked comparisons, client and provider stage latencies, command frequency, task counters, recovery, health counters and independent checks. One row is one aggregate, never a raw observation. [Isolated](evidence/isolated.jsonl) exercises the production state owner and client on a private endpoint with a controlled provider. Its counters include setup when labeled `allOps` or `totals`.
- [Fan-out](evidence/active.jsonl), [mixed traffic](evidence/mixed.jsonl) and [discovery recheck](evidence/recheck.jsonl) separate sustained event delivery, foreground-style reads under contention and new vs reused connection costs. [Exploratory trials](evidence/exploratory.jsonl) are retained failures and design comparisons on earlier isolated builds. They are excluded from release statistics.
- [Graphics](evidence/graphics.jsonl) covers controlled background probes and synthetic verdicts only. Its clocks and populations are independent of R1 performance windows.
- [Verifier](../../../tests/evidence.py) checks hashes, shape, counts, quantiles, terminal identities and budget comparisons. A consistent record can include a failed target. Neither a record nor a verifier substitutes for a run on the eligible machine.

## Acceptance matrix

| # | Requirement | Executed checks and findings | Scope or unresolved test |
| --- | --- | --- | --- |
| 1 | Resource identity | [Core](../../../tests/qualification/Core.swift) exercises duplicate/reused tokens, process birth changes, epoch rollover, display replacement, expiry during sleep, missing slots, scopes and an additional allocated space in a 61-workspace projection | Native token identity is evidence only. Live focus alias is at most a candidate |
| 2 | Determinism | Nine legacy steps from [observations-v1](../../../contracts/examples/observations-v1.json), Swift properties, three disjoint 128-seed blocks through a separate Python oracle. 36,864 checked transitions per build. Debug and optimized outputs match | Controlled time and synthetic complete memberships. No claim of an independent human audit |
| 3 | AeroSpace | Independently matched pinned client and server version. Actual passive subscription attached. No full inventory command is linked. [R1-D01](04-delta-register.md) records why the earlier build was withdrawn | Server enabled state and authoritative membership unavailable. Vendor path qualified only for this release |
| 4 | Owner workspace and displays | Bracketed a finite production snapshot with stable, separately decoded external publications and CG display observations. 20/20 owner rows matched assignment, visibility, focused workspace and reported occupancy. One real display, laptop reported matched and external reported fallback. Both bank filters returned ten rows | Agreement with the publications does not independently validate the WM's current membership. Multi-display, internal names, extra namespaces and reorder were covered in fixtures |
| 5 | Missing, partial, expired and conflicting | [Adapter](../../../tests/qualification/Adapter.swift) and [feed](../../../tests/qualification/Feed.swift) exercised absent, disabled, incompatible, truncated, malformed, duplicate, contradictory, old, stalled and nonmonotone input. Stale publications and focus expire. The live forced-read series included an actual conflict | No permission was revoked, no application was forced into a damaged state. Disabled simulation remains synthetic |
| 6 | Exclusive owner | Foreground ready and stopped records, same-session repeated reads, finite fallback, explicit failure without a session, SIGINT, HUP, TERM, SIGKILL, stale endpoint and competing starts | No automatic registration. No background service lifecycle claim |
| 7 | Authentication | [Isolation runner](../../../tests/bench/isolated.py) rejected a wrong executable, an incorrect endpoint mode and a symlink. No request bytes went to the impostor. One malformed and one truncated authenticated frame were rejected. Correctly signed peers shared an endpoint | Same-account read profile only. No second user, real fast-user switch, Developer ID client or remote authentication trial |
| 8 | Subscriptions | Sequential and future cursors, old-session gap → seed → end, contiguous short replay, larger lag, expired limits and cancellation. Gap and end never acknowledge unseen state. A blocked reader timed out. Two cancelled watches and two explicit cursor gaps in the isolated fault case. One 60 s live watch delivered its seed, eight sequential changes and an end without a gap | Source continuity independent of local delivery. No provider claim of gapless history |
| 9 | Load | Unequal costs and 100 rotating principals in the real native reservation path. 153,600 offers. No unresolved tickets or obsolete synthetic issues. 64 simultaneous fresh requests produced 24 admissions and 40 busy results. Ten 60 s active windows per tier. In 18 mixed trials all 14,040 timed reads completed, with one intentional slow-subscriber cancellation in each trial | See [admission and saturation misses](performance.md#investigating-admission-misses). Synthetic intent fences, no actual global input |
| 10 | Provider isolation | Real supervised reader suspended. 20 cached reads during the stall, worst CLI 21.624 ms. Watchdog retired the stalled tree. A killed reader also recovered. Two source gaps, epoch 3. Isolated provider timed out, recovered and did not create a client gap. One in flight and a single trailing refresh under 10,001 hints | No injected failures into AeroSpace. Independent vendor death and actual docking, locking or sleep require later trials |
| 11 | Cleanup | Verified process birth and disappearance on controlled exits. Checked zero owned connections, watchers, buffered bytes and unresolved work at orderly shutdown. 10,500 watch cancellations, FD 9 → 9 and 1.094 MiB growth after 60 s. Address and Thread Sanitizer suites both passed | SIGKILL cannot attest in-memory receipts. Simultaneous kernel failure or destruction of both supervisory levels remains outside tested failures |
| 12 | Human and JSON parity | Same [typed answer](../../../packages/runtime/Reply.swift). Verified the complete action names and projected workspace IDs in real text, parsed JSON for every read, six-request reusable lease, sequential ordinals and stream framing. Bad batch lines, nested sessions and unknown actions fail | Projections at different instants may have different ages or revisions. No external ABI promise |
| 13 | Read-only enforcement | [Launch vectors](../../../tests/fixtures/aerospace-read-profile.json), parser rejections, [source and symbol guards](../../../tests/verify.py), immutable policy, no synthetic effect symbol or injectable production profile. Publication tests reject symlinks, hard links, nonregular entries, oversized files and malformed content | Pin and static checks reduce risk. They cannot prove purity of every OS or future vendor build |
| 14 | Resources | [Measured](performance.md) release path, CPU, physical ledger, RSS, wakeups, churn, response quantiles, admission, connection setup, consumption by rate and latency under coalescing | System power, allocation rate, causal attribution of latency outliers and signed distribution remain unqualified. See [native profiling](profiling.md) |
| 15 | Independent desktop | Existing WM and bar retained process identity and start times. Hashes of the WM, Karabiner and bar configuration files remained equal. Independent version requests still reached the WM after client, worker and owner faults | Point-in-time checks. The [later independent timeouts](05-verification-evidence.md#supplemental-clean-checkout-and-observed-backend-delay) show that provider availability can fail independently. No proof of every shortcut |

### Live fault and ownership details

- Exactly one of 12 concurrent observing processes acquired ownership. The other 11 returned `alreadyRunning`. A separate 12-process finite race produced one result and 11 `busy` replies. A subsequent watch found no collector.
- A wrapper exited without signalling its child. The observer, worker and subscription disappeared in 27.975 ms from release of the wrapper to the final disappearance check, including test polling. One forced observer death left a stale endpoint. The next finite read recovered, then a newly bound session survived an independent check and stopped on HUP.
- A sample of test-owned process arguments confirmed the private child, exact subscription and all four short version requests across four refreshes. No arguments were retained. The first harness compared literal executable paths and stopped because macOS spelled the same directory `/var` and `/private/var`. The corrected check resolves only the executable and compares the complete argument suffix exactly. This was a test fix. The executable and launch vectors were unchanged.
- A per-test process restriction hid console metadata. Access failed as `unauthorized`. Denying file reads of the pinned tool yielded 30/30 typed unavailable results and reason `incompatible`. The shared owner made one initial attempt and three retries, opened the circuit with no reader children left, then made one more attempt on demand. Independently hiding only the published rail files kept the real version and direct topology, with unknown occupancy and bank disposition. Removing the child restriction restored a normal finite read. No real permission, application or file was changed.
- The CLI format and output checks in [the demonstration](03-implementation-report.md#observed-demonstration) were run again from the build directory after the measured observer exited. The three live idle intervals had no consumer calls inside them. End-of-window health queries and the repeated CLI demonstration are excluded from those timings.

### Supplemental clean checkout and observed backend delay

After the 227 archived aggregates, a clean local clone of [c164b2b](https://github.com/nkuhanas/halcyon/tree/c164b2b4e35128c8c11911423fc15854238b71aa) rebuilt both arm64 products and passed debug, release, all three oracle blocks, the symbol checks and the historical verifiers. The checkout stayed clean. Executable source was identical to `fef346f`. The separate release had a different ad hoc CDHash. The following additional checks stay outside the earlier distributions.

**Observed vendor timeouts.** An independent, pinned CLI version check timed out after the first cross-build session had closed. An intervening standalone version check succeeded in 10.61 ms. Another timed out on preflight, with no Halcyon process running. Both failed checks used a two-second subprocess deadline. The first attempt had already rejected the mismatched client and recorded complete observer cleanup. No WM recovery action was performed.

The follow-up measured four serial groups. Each group consisted of a direct version request and two finite `halcyon health --json` reads, with 700 ms after each sample. Below are all wall times in ms including process launch, verification or decode, and cleanup. Every direct version call exceeded its two-second deadline. Every Halcyon response returned `origin=finite`, `quality=unavailable`, `lastFailure=timeout` and no verified facets. No complete result was inferred. The incident occurred naturally. Do not induce a hang or repeatedly probe an unresponsive server.

| Group | Independent check | First finite read | Second finite read |
| --- | ---: | ---: | ---: |
| 1 | 2,006.548 | 1,296.492 | 1,282.865 |
| 2 | 2,010.456 | 1,283.634 | 1,281.936 |
| 3 | 2,012.155 | 1,286.605 | 1,289.626 |
| 4 | 2,011.319 | 1,283.043 | 1,285.549 |

WM, bar and configuration identities stayed equal throughout those 12 samples. The independently running WM had 23 more open descriptors at the end of that short interval than at its start. Other desktop clients existed. Attribution, peak and internal cause are unknown. Stop rechecking on persistent failure. A later sample found 13 vendor descriptors, no observer and a successful standalone response in 10.988 ms. There was no new WM crash report in the checked local diagnostic directory. Neither observation rules out a hang. A stopped Halcyon tree does not guarantee that the external WM can answer immediately.

**After recovery**, each of the two production builds hosted a session in turn. Its own client read state. The other build got `unauthorized` and no view. Each host counted one rejected peer, four offers and four completions, no unresolved work and all three processes retired. The post-exit version checks succeeded and the WM and bar kept their identities. Vendor descriptors measured 13 before this pair, 14 just after each run and 13 again after settling. An [isolated repeat](../../../tests/bench/build_identity.py) with the two qualification builds also passed in both directions with zero view bytes for the rejected client. A same-build negative control exited 2 as unqualified.

**Disposition.** Preserve the separate availability failure alongside the passing deadline checks. Attribute it to an unavailable dependency at the interface. Neither a crash nor a cause was established. No restarts, changes to power policy, application activation or new privileges. Investigate another naturally occurring stall with bounded, private native diagnostics before relying on continuously current state. Retain the passive snapshot and sequence requirement for the next backend.

### Boundaries and negative evidence

The passive adapter reports the age of a file or of a received hint. A script may have rewritten a file containing an older underlying observation. No provider action, new permission, event tap, default handler change, live screenshot, external message or permanent setting is authorized. A consumer must check coverage even after a successful command. The current observer cannot supply a faithful layout planner, complete membership or WM control. Use complete fixtures only for offline work.

The earlier broader read surface is explicitly superseded in the [delta register](04-delta-register.md). In particular historical live labs may cause layout or focus changes. Their old numbers cannot be combined with these measurements. The remaining partial result matches the owner's revised contract. Independent power and graphical gates remain open.

### Build, replay and measurement controls

- Apple Swift 6.3.3, driver 1.148.6, `swiftlang-6.3.3.1.3`, `clang-2100.1.1.101`, SwiftPM 6.3.3, Command Line Tools `26.6.0.0.1781586589`, macOS SDK 26.5 (25F70), target `arm64-apple-macosx26.0`. Swift 6 language mode, complete strict concurrency, warnings as errors. SwiftPM debug for behavior and sanitized cases, release `-O` for comparisons. Python 3.15.2 for the qualification drivers. No full Xcode, XCTest, Swift Testing or Instruments required for the executed suite.
- [Fixture](../../../tests/fixtures/replay.json) specifies SplitMix64, 96 steps/seed, 20 slots and TTL 100. The separate [oracle](../../../tests/oracle.py) emits inputs and derives expected epoch, high-water sequence, focus, quality and counts without Swift state. Seed starts 73,001 and 281,090,041, 128 consecutive seeds each. Output SHA-256 `014a803cc6984cd8e5ace9051ec46f0d7cba68d1ed40213f5036c57ab0c98058` and `e3b1350c75cfb8b897898ce93132fe88bb86cba6ac42dd10c5f7021d36df891b`. A third start, 1,519,994,040, was randomly drawn after hashing the frozen binaries. Its 12,288 additional outputs matched independently in both builds with digest `12286249d58c93fdc7008930cfdcf35e2efb09e189dc59d3d24708e2f418a075`. These cases are now reproducible and public. Continue rotating unseen seeds on later changes.
- [Counter definitions](../../../tests/bench/meter.py) use Darwin `proc_pid_rusage` v6, process birth guards, machine timebase conversion for CPU, interrupt and package wakeups, exited children and task energy. Physical footprint uses the task ledger. RSS and malloc bytes in use are separate. Summed task footprints can include shared costs. Peaks over a sampled tree can miss transients. Task energy is a counter delta on the processes sampled at both ends. It excludes vanished child energy and system-wide costs. No privileged power collection.
- Per-operation stage timestamps come from the release clock and signposts. External CLI wall timings include process start, stdout, exit and parsing. Counter sampling and peak probes are separated from latency runs. Per-client measurements include native clock overhead. Logical fixture hints in a batch are separate reducer-facing events. The notification delivery interval ends at decode. Full detail including warmup and first-sample treatment is in [performance](performance.md).
- The real observer had no consumer requests inside each ten-minute window. Independent qualification processes, compilation, ordinary desktop activity and a separately named synthetic session could coexist. Task counters are scoped to each cohort. This precludes a controlled whole-machine energy or noise-free scheduling attribution. Repeat with stable power and matched thermals for release promotion.

## Reproduction

Use the pinned toolchain, a clean checkout and Python 3.11+ with assertions. The offline commands never contact AeroSpace. They preserve nonzero failure exits without XCTest. Run the [three historical validators](../../../README.md#check-the-historical-bundles) separately with their existing Python dependencies.

```sh
tools/verify.sh
python3 -B tests/evidence.py
```

The default evidence check reads the historical aggregate archive, including per-trial notices, standalone and mixed CPU measurements, and the paired discovery stage comparison. `python3 -B tests/evidence.py --require-targets` returns 2 while a recorded numeric target is missed. This mode is intentionally stricter than an archive consistency or unit check. Do not treat the existence of the recorded misses as proof of the current build's timings.

### Synthetic qualification on a graphical login

Run after `tools/build.sh` or the offline commands. None of these uses the production endpoint. Each suite freezes the binaries in its own private scratch directory, checks signatures, records digests and retains aggregate files there. Keep the directory private and delete it after reviewing the results. Review an individual run with `python3 -B tests/evidence.py --folder "$RESULTS" --suite isolated --require-targets`, replacing the suite name to match. Never commit the scratch tree.

```sh
tools/sanitize.sh
python3 -B tests/bench/meter.py
python3 -B tests/bench/suite.py isolated
python3 -B tests/bench/suite.py active
python3 -B tests/bench/suite.py mixed
python3 -B tests/bench/suite.py recheck
```

To check peer identity without a vendor, build the same revision from a second trusted checkout using `tools/build.sh`. Then run `python3 -B tests/bench/build_identity.py --other "$OTHER_CHECKOUT/.build/release/halcyon-check"` from the first checkout. The script requires distinct CDHashes and runs each owner in a private namespace. It never attempts to change a signature.

The [suite runner](../../../tests/bench/suite.py) orchestrates the same small drivers used here. `isolated` includes pressure, spoofing, frames, overload, 100 churn cycles, paced and burst reads and discovery. `active` takes about 33 minutes and includes up to 100 processes in a subscriber cohort. `mixed` takes about five minutes. It combines healthy and blocked readers, synthetic stalls, hints and three concurrent readers, three repetitions at each of two request rates per tier. `recheck` repeats discovery separately with paired stage measurements. They use unique socket namespaces removed on teardown. Keep any results with gaps, rejections or failed deadlines. Avoid combining independent percentiles. For a controlled performance comparison, run suites serially, match system conditions and record any unrelated load.

### Explicit passive live qualification

Only the following mode contacts the actual desktop provider. It assumes the pinned CLI, matching running WM, active rail, its existing publications and reference configuration files in place. No active Halcyon session should own the endpoint. It creates temporary foreground observers. It exercises faults **only on the test observer and its own supervised worker**, never on an existing user process or an independently running provider. The output directory stays outside the repository.

```sh
python3 -B tests/bench/suite.py live --live
```

This includes the [production tests](../../../tests/bench/production.py), [temporary availability restrictions](../../../tests/bench/absence.py) and [idle trial](../../../tests/bench/live.py). Allow at least 36 minutes. The restrictions use the deprecated macOS `sandbox-exec` test utility to deny specific reads for that child tree only. If unavailable, report that case unqualified. Do not move a real executable or change its permissions. The production runtime does not use this test utility. The separate [graphical procedures](graphics.md#reproduction) are never triggered by this command.

The R1 scripts refuse to assume a complete provider, retain outputs in memory during checks and report only aggregates. Sensitive raw inputs, system activity, real PIDs, socket identifiers and window or app inventories are excluded. For a new revision, review privacy, conditions, failures, source hashes and all promotion gates before preparing a new evidence package.
