# What the evidence establishes

[Run the walkthrough](README.md) · [Workflow limits](workflows.md) · [Passive decision](../R1/04-delta-register.md)

## Review findings

[Reproduce all three](../../../tests/shadow-review/reproduce.sh) builds an archive of `4f8672ff214d04c7cd28e7c3c494ec5120d72dad` in a disposable directory and links the [failure harness](../../../tests/shadow-review/Baseline.swift) against that code. The following are **failures in the reviewed revision**. The harness must reproduce them there even after the new implementation passes.

```text
40/60 admitted. Same key 60/40 duplicate(30064771073). Substitution verified. Writes 3
Partial compensated. Reservations 0. Held 3. Next edit denied(Delegation.LeaseDenial.quarantined)
Turn 26. Footer 26. Editor 4
Idle turn. Counted 1. Attention invalidated
```

| Invariant now | Evidence |
| --- | --- |
| A reservation closes on a terminal outcome. A hold has a separate lifetime. | [Recovery](../../../packages/offline/Recovery.swift) matches the original issue, effect class and every target incarnation with independent readback. It checks continuity, complete membership, topology and a later observation sequence. An unchanged logical tree can have a new observation. A mismatch leaves a reason and stops release of the group. It cannot turn the old unknown receipt into success or revive a dead grant. |
| Work actually resumes after compensated partial execution or revoked issuance. | [Fault barriers](../../../tests/offline/Faults.swift) and the [shared-path matrix](../../../tests/offline/RecoveryGrid.swift) inspect siblings, retained holds, refusal and a subsequent authorized edit. The matrix has 77 rescues with new work and 11 deliberately unsafe geometries withheld. Zero reservations alone would pass the broken baseline. |
| A retry means the identical effect. | [Intent](../../../packages/delegation/Intent.swift) and the [broker](../../../packages/delegation/Broker.swift) bind immutable arguments at admission, retry and final issue. Equivalent input order is canonicalized. The same key with another ratio or model edit conflicts. Dispatch rejects a substituted plan before reaching the sink. Matching retries return the old identity without a second write. Eviction cannot authorize replay. A fresh grant has a different scope. Receipts exclude private request contents. |
| Time alone cannot type or withdraw attention. | [Input cases](../../../tests/offline/Inputs.swift) and the [playback schedule](../../../packages/offline/Playback.swift) distinguish no intent, attempts, delivery to the addressed lifetime, withholding and supersession, including idle, same-slot input, closed or absent editors and late launch. Both 120-turn controls deliver 120/120. Workflow at turn 26 delivers four. Manual input does not advance the clock. The UI and trace also report outstanding work and held targets. |

## Coverage and proof boundaries

| Class | Exercised | Limits |
| --- | --- | --- |
| Synthetic desktop | Both 120-turn controls, separate editor counters, 40 bank and topology bindings, membership assumptions, refusal, local insertion, resize, solo, float, display loss and replacement, cleanup and re-enrollment. [Five scenario traces](evidence/desktop.jsonl) with 600 ordered cuts. | The selected set is complete only inside an invented workspace. No claim about native Spaces or actual placement. |
| Synthetic applications | [Typed workflow qualification](workflows.md) through the real parsers, requests, refusal and readback code. A fake peer can reply successfully without changing the target. | No launch, DDS, shell or tmux connection to the owner’s applications. Each live workflow remains unqualified. |
| Real processes, synthetic resources | [Four-process run](evidence/delegation.txt) with actual local peer checks, expiring enrollment, owner control, scoped projections, streaming, widget, proposals and revocation. Separate pressure run with six client processes. | These clients are qualification programs. There is no client endpoint in the UI, no network listener and no grant over real observations. Protocol time in the schedule advances by explicit turns. |
| Observed macOS | One bounded production R1 read with partial coverage. Real task counters, IPC, signatures and private bitmap software rendering on the development Mac. | The new sources were built and analyzed. Test feeds supplied their inputs. No local AX window or display inventory from the new adapter was collected by this pass. |
| AppKit | The AppKit host builds. Shared surfaces, hit testing, timing accounting, redraw damage, visibility transitions and retirement of obsolete presses run against private bitmaps and injected callbacks. | The visible application, key delivery, real occlusion and layer timing require the [owner checklist](README.md). No physical input sampling, compositor timing or visible-cadence result. |
| Live effects | **Disabled.** The working desktop retained its existing writer. No activation, file reassociation, real workflow execution, input, capture, service, desktop or permission change. | No qualification of effects or rollback under a live handoff. No authority to replace AeroSpace. |

### Clean checkout

At `6018130678995de3b7a68db695b5f20f3c47f02d`, a clean clone passed `tools/verify-shadow.sh` with the existing schema interpreter. The tree remained clean. The qualification uses synthetic resources and local software bitmaps. No live observation is part of this command. The review wrapper also runs a short private frame profile and verifies the current archive against its measured source and the three test files added at `0aa7a42aff9913320e491052e720d601fe55898e`. The [longitudinal measurements](performance.md) run separately.

| Gate | Result |
| --- | --- |
| SwiftPM and isolation | Debug and optimized release with strict concurrency and warnings as errors. Separate signing, import, symbol and graph checks passed. Production scope unchanged. |
| Prior behavioral contracts | Ten P0 placements and two inert refusals reproduced over ten canonical runs. R1 replay, independent oracles, private namespaces and worker regressions passed. G0.T, the original eleven hashed inputs and the P0 package verified. Earlier disposition text in frozen verifier output is historical. |
| Stress and replay | Two 50,000-command sequences across five scenarios, including manual holds. The two build modes agreed on 600 ordered records, split and refusal, the multi-process schedule and 15 synthetic PNGs. |
| Failure paths | The pinned [old errors](evidence/failures.txt) reproduced. Current controls, eight-member draft limit, 88 recovery combinations, enrollment failures, partial frames, discovery gaps and timeouts passed. The earlier failed trials are listed below. |
| Sanitizers | Separate debug builds with Address Sanitizer and Thread Sanitizer ran the worker regressions, planner, delegation, simulator, desktop, private rendering, workflows, injected reader, shadow checks and IPC. The full clean run passed. No sanitizer findings were reported. |
| Visual comparison | The previous 17 Offline PNGs differ from current rendering. Changed counters, layout and controls make byte identity with that historical UI inappropriate. Their hashes are preserved. The new gallery is independently compared across the current builds. Host rasterizer differences against archived PNGs are reported for visual review. |
| Numerical history | Both prior strict gates remain open. The current [budget subset](performance.md) is evaluated separately from integrity. |

### Reproduce the gallery

After the headless gate, use fresh output directories in a private scratch area. The first command with `--export` reruns both builds’ synthetic traces and diagrams. The standalone renderer adds the 17 simulator scenes, five of which are included with this review. The two host comparisons print any differences against the archive. A debug/release difference on the same host is a hard failure.

```sh
out=$(mktemp -d)
python3 -B tests/verify_shadow.py --export "$out/shadow"
.build/release/halcyon-preview --render "$out/simulator"
python3 -B docs/phases/Shadow/verify.py --compare-preview
```

An isolated copy of the evidence failed verification on each of seven deliberate changes. The first changed an artifact without updating its digest. The other six kept matching digests and changed a split coordinate, restored a widget after revocation, invented an input, changed PNG dimensions, changed a repeated operation count or unbalanced the IPC totals. The unchanged control passed before and after the exercise. The archive is reviewable evidence under Git history. A digest alone cannot prove that a benchmark ran.

### Independent result checks

- [Shadow driver](../../../tests/shadow/Check.swift) and [split trace](evidence/split.txt) show two selected windows in slot 9 on a 2× screen. Global point rectangles become `(6,44,747,888)` and `(759,44,747,888)`. The 6-point gap and both outer insets account for the 1512-point width. Three other windows stay outside the draft. Trying to move the leftmost member left preserves the preceding tree. A third window can split a selected leaf without moving the other branch. Banks fold on a single panel. Mixed scales, negative origins, changed IDs, replacement births and ambiguous joins cannot supply missing authority.
- [Inventory cases](../../../tests/inventory/Identity.swift) cover geometry, ephemeral aliases, contradictory joins, app/window lifetime and order-independent enumeration. The metadata decoder distinguishes missing screen order, malformed flags, unknown opacity and transparency. [Session cases](../../../tests/inventory/Lifecycle.swift) inject invalidations before and during enumeration, exhausted buffering, blocked workers, source replacement, expiry and teardown. A coalesced follow-up cannot restore a retired observation.
- [The authority schedule](../../../tests/delegation-ipc/Schedule.swift) compares each turn with a separate owner-only desktop. It checks the addressed editor, its delivery count, selection, slot, primary geometry and platform readback. At turn 25 a stream write is deliberately fragmented. The grant is fenced before any agent work at 26. The receiver gets a one-byte prefix and no usable frame. The outstanding model becomes `effectUnknown` and the queued layout becomes `cancelled`. The callback at 28 cannot write. A second agent cannot resume, cancel or inspect the first grant. Removal and return at 40 and 54 change display lifetime. At 61 new evidence reconciles the old target and a new grant receives its own stream. A new model edit at 62 and layout at 63 verify. A resize is cancelled at 65. The grant closes at 90. Turn 120 ends at **120 deliveries, three verified operations, one unknown, two cancellations, no outstanding work or held targets**.
- [IPC negatives](../../../tests/delegation-ipc/Negatives.swift) try wrong peers and bindings, changed credentials, replay, pre-enrollment reads, all five forbidden global authorities, expiry at equality, torn requests, pressure, process death, restarted brokers, stale handles and history churn. The controller waits for and reaps its children. [Intent cases](../../../tests/delegation/Intent.swift) and the [effect matrix](../../../tests/offline/Faults.swift) test exact retries, changed ratios, changed model payloads, stale scope, denied substitution, retirement, compensated geometry and every sibling. A retained old receipt is never upgraded by later recovery.
- [Owner/agent rehearsal](../../../apps/preview/ShadowChecks.swift) drives the same hit targets as the preview, including pointer release across a grant fence, telemetry churn, movement while work is pending, hidden-source cancellation, paging and the eight-member selection limit. [Rendering checks](../../../apps/preview/Checks.swift) compare repeated draws and reference pixels. The historical 83 emission positions still map to 56 transports. The four Firefox and Obsidian positions stay explicitly unsupported. Simulation tests routing only. They install no receiver and cannot certify a physical keyboard.

### Failures found during integration

1. A separately scheduled recovery could abandon a manually issued layout after the scripted fault had been skipped. This reproduced in the shared desktop. Scripted recovery now owns just the precise injected failure. [Interruption tests](../../../tests/offline/Inspection.swift) start manual work at turns 0, 6, 24 and 31. An owner replacing the failure also invalidates the old scheduled rescue. Coverage includes explicit cancellation and independent completion.
2. A retired grant could leave unavailable actions in the palette or offer allocation during quarantine. The palette and inspector now use current readiness, clear private rows and retire gestures on authority changes. The owner still sees terminal counts, outstanding operations, held targets and pending cleanup separately.
3. A proposal could strand newly checked windows after its last original anchor was removed. This reproduced with two pending arrivals. The empty tree now retires. Rebuilding while solo or floating cannot silently discard reversible state.
4. An app’s focused child element was an unreliable window signal. The new reader samples the application’s focused-window reference on both sides of enumeration. It matches the same element lifetime and PID in this cut or reports unknown. App frontmost status remains separate. This is source and synthetic evidence only.
5. The first scheduled observer used a full cooldown on an isolated change. The revised scheduler combines a quiet burst briefly, preserves the cooldown under load and retains explicit gap recovery. Both full costs remain in the review package. A latency distribution describes only the population actually sampled.
6. A clean checkout at `4e1a917` caught a platform class named in a comment outside its allowed file. The old source verifier was also missing the new single-attribute focus read. The comment now describes the signals. The [source check](../../../tests/verify.py) permits exactly one such call on the application’s focused-window attribute. Substituting a description attribute in an isolated source copy was rejected. The linked-symbol and forbidden-operation tests are separate.
7. One preliminary IPC benchmark reached its watchdog. The retained [partial cohort](evidence/interruption.json) records the errors separately. A full run at the identical implementation passed after restarting the qualification without changing the timeout. [Measurement notes](performance.md) distinguish a possible suspension from a confirmed cause.
8. The inherited [watchdog retry](https://github.com/nkuhanas/halcyon/blob/cb6d1e03dd44679ff2e79714a683862aa4419993/tests/qualification/Watchdog.swift) timed out once under Thread Sanitizer at `6018130`. Its pre-retirement response stamp was **2.089 ms after** retirement had started. The trace showed one worker at a time, no accepted late frame, an old group reaped before replacement and zero unsettled reservations. It confirmed just **one of two** group exits. No process matching that test executable remained when checked. This cannot establish the missing group-exit observation. The timeout and timing overlap both make this a failed trial. No sanitizer data race was reported. Six standalone repeats of `.build/qualified-thread/debug/halcyon-check watchdog-retry` on the same build verified both groups and the full ordering every time. The longest cached and drain reads in those repeats took 6.892 and 3.129 ms. See [all seven summaries](evidence/watchdog.json). No delay, limit, counter or assertion in R1 changed. Scheduling variance is a hypothesis. The exact cause is unresolved.

## Passive production check

One explicit `.build/release/halcyon snapshot --fresh --json` was run from a clean build at `b04cf473c4dbe24384c96db93dc720362d520eca`. It exited 0 in **384.27 ms** wall time including subprocess setup. The finite response was partial, contained owner slots 1–20 and both banks, reported `completeMembership=false` and `windowUniverse=focusHintOnly`. It exposed no full window list. The isolated process group was gone after completion. Output was reduced in memory to these facts. There is no live trace in Git. This is one observation, insufficient for a latency gate, complete provider cost or actual display binding. The production CLI and AeroSpace reader did not change.

## Historical results remain open

The R1 archives are separate data sets. Both verify structurally. Both strict checks still return **2**.

| Strict check | Prior numerical misses |
| --- | --- |
| `python3 -B tests/evidence.py --require-targets` | Admission, mixed 50 Hz CPU and a warm p99. |
| `python3 -B docs/phases/R1-review/verify.py --require-targets` | Admission, mixed 50 Hz CPU, owner polling and watching CPU, a warm p99 and burst and paced connection rejections. |

No native or synthetic interval in this package cancels a miss. The old Offline cohorts and reference images are preserved. Only links from their guides to moved Swift sources were redirected to the reviewed Git revision. Use the new traces and images to inspect current counters. The earlier visual evidence still describes its original code.
