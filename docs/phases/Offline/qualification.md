# Integrated qualification · 2026-12-15

[Run and inspect](README.md) · [Measured costs](performance.md) · [Authorized scope](../../../deltas/HAL-DELTA-0004.md)

**Recommendation for review** — Accept the offline demonstration within its synthetic boundary. Keep live activation on hold. No physical application interaction, independent input seat, OS display control or native desktop replacement has been demonstrated.

## Tested implementation

Qualified Swift source revision `fcc0b60729fe44eeefa1c451669c328ce1f66711`. To compare a review checkout with the qualified source, run the following from its root.

```sh
git diff --exit-code fcc0b60729fe44eeefa1c451669c328ce1f66711 -- \
  Package.swift apps integrations packages tests/metrics tests/planner \
  tests/delegation tests/simulator tests/offline tests/qualification
tools/verify-offline.sh
```

A clean local clone used the existing schema Python via `HALCYON_HISTORY_PY`. All new tests are offline. R1 integration tests use private client endpoints, their own binary and bounded fixture workers. The existing Mac session supplies the eligible login context. No command in the suite starts the live observer or enters the AppKit application loop. Normal debug and release builds use strict Swift 6 concurrency and warnings as errors. Signatures here are local build identities, with no distribution qualification.

| Check | Observed result |
| --- | --- |
| [Planner](planner.md) | 12 P0 cases, 10 exact placements and two inert refusals. Both bank loss orders, suspended agents, 1,024 generated transitions, depth 1,000 and ten independent shuffled processes passed |
| [Broker](delegation.md) | Exact A7 trace and 120 owner ticks. All 14 issue barriers, crossing attempts, enrollment, rights, duplicate keys, guessed cursors, slow receivers, partial sends, expiry and disconnect passed. 100 peers held 200 reservations and 400 frames. Zero stale issues |
| [Simulator](simulator.md) | Independent readback distinguished ignored, partial, delayed, lost-acknowledgement and unobserved changes. Sequence 40→41, missing 42, reseed 45 and a separate source gap at 46 passed. Reused IDs, stale commands after cold reset, competing writer, recovery, parking undo and rollback passed. 32 delayed issues, oversized publication gap and 512 mixed operations exercised bounds |
| [Integrated turns](../../../tests/offline/Integration.swift) | Both runs matched the owner-only control at every tick. The primary tree, editor input count, selected window and slot stayed identical. The agent frame at `[-1588,46,782,942]` came from readback. Disconnected surfaces lost all frame and display bindings |
| [Faults](../../../tests/offline/Faults.swift) | Eight composed planner, grant and readback barriers include refused, expired, held, superseded and abandoned work. [Mixed sequences](../../../tests/offline/Mixed.swift) passed 2,000 actions per build and 50,000 more in release across five scenarios |
| [Application and rail fixtures](../../../tests/offline/Workflows.swift) | All 83 positions matched the pinned 56 destinations and registry paths. Four unsupported emissions refuse. All 20 switches and sends, exact tab targeting, superseded launches, replaced terminal presentation, 11 shared providers and no-demand checks passed |
| [Native drawing](../../../apps/preview/Checks.swift) | Input through the shared hit map and keyboard handler, notch exclusion, overflow, panels, allocation, replay and hidden rendering passed. Five scenarios × 120 ticks × two sizes matched full repaints in pixels and hit targets per build. The 17 distinct PNGs matched in debug, release and a separate preview-only build on this system |
| [Measurement archive](../../../tests/bench/offline.py) | Both 247-record cohorts passed structural and terminal accounting checks. The 51 allocation rows also matched across runs. A separate negative check rejected 15 modified cohorts including a missing trial, duplicates, absolute counters, stale or unsettled work, wrong allocation digests, missing footprint, incomplete pressure and inverted percentile order |
| [Product boundaries](../../../tests/verify_offline.py) | SwiftPM graph, source imports, linked libraries, symbols and local signature checks passed. Separate scratch builds of the planner runner and preview contained no R1 provider, observer or qualification objects. Production `halcyon` cannot reach fixture actions or the simulated sink |
| [R1](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tools/verify.sh) | 36,864 oracle observations per build, passive profile, cancellation, bounded queues, shared cache, session loss, gap/reseed, cold invalidation, expired count and strict frames passed. Overload, wrong-build client, spoofing and worker regressions ran only in test namespaces |
| [Sanitizers](../../../tools/sanitize-offline.sh) | AddressSanitizer and ThreadSanitizer passed separately for the R1 worker cases and offline planner, delegation, simulator, desktop and headless preview. No inference about unexercised native callbacks |
| Historical checks | P0.0, discovery and G0.T consistency passed. Both R1 aggregate packages passed consistency. The two numerical checks below remain open |

```text
Canonical planner   074bb8a58ea6f59fc6dc2a51d546a81338507e29080444b94db0027356149ede
A7 broker trace     29579152f0897aa9fa368c2029412b62d42ae083ad0f9460ffeb06ce9cb7e8d9
Desktop trace       ddab31542d4365426a8d4a9d118beaaead0a01cb4855c72eaf7d382997cd4097
```

The hashes cover the exact sorted JSON or trace bytes including final newline. The verification scripts compare independently executed processes. Fonts and rasterization can vary between macOS releases. The gallery comparison applies to the reference host.

Two optional release sweeps also passed. The planner used 256 seeds with 256 transitions per seed. The desktop exercised 1,250 sequences of 400 mixed commands across the five scenarios. The 500,000 commands include the normal 50,000-command stress run. Run after the full verifier.

```sh
.build/release/halcyon-plan-fixtures tests/fixtures/planner 1776 --soak
.build/release/halcyon-desktop-check soak
```

A separate offscreen size sweep exercised the same controls with 12 additional content sizes between 1041 × 661 and 2200 × 660, including a tall 1140 × 1160 and widths 1199, 1200 and 1201. Six of those sizes also passed incremental repaint comparisons. This was an exploratory check using a temporary test driver. The standard verifier covers the minimum and reference sizes.

## What the demo proves

The [120-tick authority oracle](../../../tests/delegation/Trace.swift) retains the original two-window request and compares foreground app, key window, workspace, keyboard route, pointer, clipboard count and delivered ordinals. The [interactive replay](../../../packages/offline/Playback.swift) uses a three-window tree so a queued resize can affect two leaves disjoint from an already issued edit. The demo denies foreground focus at 12. The oracle also denies global typing. All attention and input in these checks are modeled.

| Tick | Revocation | Success |
| --- | --- | --- |
| 1 | `H 1/2 (#12, V 1/2 (#11, #13))` on display 2, generation 2 | Same initial state |
| 5 | `H 1/2 (#11, V 1/2 (#12, #13))` verified independently | Same result |
| 15 | Model edit issued. Readback withheld | Model revision 2 verified |
| 22 | Resize reserved, awaiting final authorization | `H 1/2 (#11, V 3/5 (#12, #13))` verified |
| 26 | One verified, one unknown and one cancelled. Widget removed. Owner tree `H 11/20 (#3, #4)` returns | Three verified. Widget continues |
| 28, 40, 54 | Late callback fenced, secondary removed, then number 2 returns at generation 3 without grant | Agent keeps its allocation |
| 61, 90, 120 | Fresh model evidence releases quarantine. The old receipt stays unknown. Owner receives 120/120 | Release at 90, 120/120 owner inputs |

Run `.build/release/halcyon-delegation-check trace` or `.build/release/halcyon-desktop-check trace` for the separate schedules. Writer handoff and rescue run inside the simulator. No lock in this implementation can fence a real third-party writer.

## Corrections found while integrating

- Rechecked simultaneous PID births independent of row order. Bound uncertain-operation reconciliation to the exact target, action and original channel. Kept another client's traffic from evicting an active grant's retry history. Fenced commands and cursors across simulated cold restart.
- Fixed clipped float restoration after repeated mixed-scale docking, pinned feasible cuts on translation and rejected too-small solo overlays. Selection of a first tile no longer fabricates prior focus. Stale placement or window evidence fails closed.
- A revoked grant can coexist with a failed display cleanup. The view now hides private content immediately, reports pending cleanup and exposes **Recover**. Recovery requires verified placement. A superseded terminal callback cannot toggle a replacement presentation.
- A held **Revoke** press initially crossed reset into a new session reusing grant 7. The reproducer failed at tick 0. Replay, reset, scenario replacement, changed hit context, modal presentation and changed default audio output now discard obsolete input. Headless controls exercise these paths.
- The original AppKit redraw policy left size changes out of automatic layer invalidation. A separate private-bitmap test reproduced an old press surviving a geometry change when a button stayed in place. The host now redraws during resizing and discards the obsolete hit map before repaint. The test verifies rejection of the held press and success of a fresh click. Dispatch of the actual window resize notification remains untested.

### R1 watchdog regression

An initial clean run failed a compound worker assertion. Splitting the checks exposed four group-disappearance failures in 120 repeat attempts. An isolated probe observed `waitpid` report `ECHILD` for the leader, followed by a transient `EPERM` on a group-existence check, then `ESRCH`. The old test stopped as soon as the check returned a nonzero result. The [test-only change](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/qualification/Watchdog.swift) retries zero, `EINTR` and `EPERM` within the original 500 ms bound. It still requires both direct reaping and confirmed absence. Persistent errors, timeouts and unexpected failures fail. No additional termination signal is sent.

A fresh qualification build at `1908a0b8c27c595facb2d8e9af3f826da8a1767e` ran 100 trials per case. Two groups hit the transient error. All 300 groups were confirmed gone, peak simultaneous workers was one, and there were no late acceptances or unresolved reservations. Reproduce with `python3 -B tests/bench/corrections.py --trials 100` after a release build. Each test checks that reads and cancellation occur during cleanup and that a replacement starts only after reaping.

| Case | Offered and admitted | Rejected | Completed | Cancelled | Reaped groups | Max cache ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Stop | 8,413 | 0 | 8,213 | 200 | 100 | 9.266 |
| Retry | 8,575 | 0 | 8,475 | 100 | 200 | 2.829 |

## Preserved limits

| Verifier | Result |
| --- | --- |
| `python3 -B tests/evidence.py --require-targets` | Exit 2. [Original R1](../R1/performance.md) has 227 archived rows including 32 exploratory. Misses include fresh and some reused admission, 54.394 ms capability p99 and all nine high-rate mixed CPU trials |
| `python3 -B docs/phases/R1-review/verify.py --require-targets` | Exit 2. [Corrective R1](../R1-review/qualification.md) has 147 rows. Admission, 161 explicit capacity rejections, 66.588 ms heavy burst p99, high-rate CPU and three ordinary owner-workload CPU windows remain open |

The archived packages, master specification, R1 CLI, runtime, local system layer and AeroSpace integration retain baseline contents. [DesktopCore](../../../packages/core/Resources.swift) exposes the existing session/epoch/generation initializer within the package. No field or wire format changed. [R1-D01](../R1/04-delta-register.md) applies even to fresh reads. Real display attribution and full provider cost are unqualified.

## What remains outside the demonstration

The [suite migration map](../R1-review/suite.md) still applies. SketchyBar's controller consumes `aerospace_workspace_change`, maintains its own `focus.tsv` and publishes separate `snapshot.tsv` and `occupied.txt`. R1 reads the last two passively. The tiler's own focus history is distinct. Before bar retirement replace assignment, foreground evidence, occupancy and visibility with a single independently seeded ledger. Replace helper triggers and the sleep plugin's assertion synchronization separately. Prove shell restart without losing state. No passive read may invoke a synchronizing helper.

Keep Karabiner physical semantics and exceptions. The preview does not install a receiver or resolve first-match conflicts. Preserve Yazi-first routing, ordinary Firefox and all profiles. Before PWA retirement separate profile launches, application routing, restoration, close policies and markers from the handlers. Qualify one disposable URL, including rollback, before removing a macOS trigger. No profile disposal, Finder reassociation or vendor retirement is part of this branch.

The AppKit loop was deliberately never entered. Visible interaction, occlusion notifications, actual keyboard behavior, WindowServer timing, physical display changes, arbitrary application concurrency, live source completeness, signed enrollment, network transport, energy at the wall and real writer exclusion remain unqualified.

**Smallest proposed live trial, separate permission required.** In an isolated test environment, use two scratch Yazi receivers with multiple tabs and disposable files. Address a single receiver birth, tab, parent and file, wait for directory load, then request one `reveal --no-dummy`. Verify the exact hover and unchanged prior selection, other tabs, other receiver, clipboard and attention. Include a same-name decoy. Treat no readback as unknown. Stop and remove only trial-owned fixtures. Leave the normal session available. [Underlying evidence](../../discovery/yazi-first.md).
