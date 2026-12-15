# P0-06 · Four ways to own the desktop

[Review](README.md) · [Capability matrix](P0-02-sovereignty.md) · [Source audit](P0-03-upstream.md) · [Roadmap](P0-07-roadmap.md) · [Owner decisions](P0-08-decisions.md)

**Start with native observation and orchestration. Keep the window backend decision open.** This gives the owner a coherent desktop model and agents a safe interface while retaining current input, file and application workflows. Treat window management and system integration as separate investment decisions. A deeper shell, file broker and device telemetry can be useful even with a permanently external WM.

## Tradeoff matrix

Assume the same two displays, keyboard roles, 20 workspaces, personal support budget, macOS protections, named applications and verification standard in each case. Costs are comparative engineering judgments for one maintainer. No measured performance rank or delivery date is implied.

| Criterion | A · Native orchestration over vendors | B · Maintained WM derivative | C · Independently owned WM | D · Broader desktop and system ownership |
| --- | --- | --- | --- | --- |
| Ownership | S4 model, policy, actions and diagnostics, S1/S2 execution | A plus S3 backend and controlled patches | A plus S4 layout, identity, executor and recovery | Add S4 shell, file and system policy, selected S2 providers to A, B or C |
| Smallest useful result | Explain drift, occupancy and failures without taking control | Expose one otherwise missing read or guarded write | Shadow planner predicts one local split and exact rollback | Share workspace, audio and telemetry providers across owner and agents |
| Baseline parity | Best initial continuity with current backend | High for a narrow AeroSpace patch. Different semantics on another base | Must reconstruct every exception and recovery case | Can preserve per-domain behavior, integration count multiplies |
| Control of placement and focus | Limited by observable tree, events and atomic operations | Can expose stable tokens, revisions and fenced commits where upstream allows | Full policy and scheduling choice. System and app behavior still external | Improves coordination around streams, tasks, alerts, capture and user intent. No new compositor power |
| Agent value | High immediately for state, diagnosis and explicit operations | Higher where backend receipts or event completeness are missing | Highest potential internal explainability, only after robust observation | Widest useful action coverage and strongest need for separate grants |
| Responsiveness hypothesis | Remove duplicate reads and shell churn. IPC tails remain | Batch inside WM, reduce round trips. AX stalls remain | Control queue and caching, risk expensive reconciliation | Shared providers can cut polling. Rendering, capture and scripting can increase cost |
| Failure domain | Vendor can fail independently. Coordinator must degrade read-only | A bad patch can crash the WM. Need a previous signed build | One maintainer owns inaccessible windows, topology and focus bugs | Unbounded UI or driver integration can take down unrelated features. Isolate measured failure points |
| macOS exposure | Mostly documented adapters plus private behavior inside vendors | Inherit private dependencies and track OS releases | Choose conservative public subset or qualify narrow private bridge | More permissions, private hardware integrations and sensitive content. S0 remains |
| Development burden | Low for reads, medium to high for reliable control | High setup plus rebase work | Very high, especially hardware and app compatibility | Medium per simple domain, very high as a program |
| Ongoing burden | Version checks, adapters, fault recovery | Upstream merges, distribution, incident triage and compatibility fixtures | Full on-call responsibility for every OS/app update | Release coordination, permission migration, feature degradation and privacy review |
| Release and licensing | Upstream channels, exact pins where supported, independent approvals | New signer, notices, component terms and potential source obligations | Own license subject to dependency rights. Sign and qualify all native work | Many packages and permissions under one plan. No silent driver or App Store guarantee |
| Exit | Stop adapter and re-enable previous path | Remove patch, return to upstream version after compatibility check | Hand back to the previous backend using fresh identity and tested rescue | Retire one module at a time, keep prior settings and native apps |
| Evidence that justifies escalation | Explicit repeatable adapter limitation under workload | Small patch fixes a measured blocker, rebases cleanly | Repeated structural mismatches across at least two credible external paths, plus sustained maintenance capacity | A measured improvement in reliability, interaction or operational reach for each new domain |

## Why there is no weighted winner

The direction changes with the owner's priorities. Time to reliable daily use favors A. Maximum layout control favors C only after paying to reconstruct identity, accessibility, topology and recovery. Minimum independent vendor maintenance can favor B or C for one domain while increasing maintenance for the owner overall. D is a coverage axis, not the last rung on a WM ladder. No unmeasured CPU score, arbitrary weighting or count of eliminated applications should decide this.

**A serious counterargument to A.** A coordinator above a poorly observable engine can become another version of today's scripts. Individual CLI commands cannot manufacture atomic tree replacement. An adapter that reconstructs identity by guessing or needs to switch workspaces repeatedly to perform a background action has failed. Downgrade that action to unavailable and try a better backend contract. If the only gain is an extra process and a JSON wrapper, stop.

**A serious counterargument to C.** Many hard failures are beneath layout policy. A reliable BSP algorithm does not create a stable AX-to-window mapping, a public per-window hide API or a guarantee of background focus. [F05](P0-05-feasibility.md) found seven windows whose onscreen flag was unsuitable for workspace visibility. An independent backend must replace the logical truth source as well as compute rectangles. The independent planner is worth testing before an independent executor.

## Compare candidates on the same contract

| Gate | AeroSpace 0.22.1-Beta | OmniWM 0.9.5 | Rift 0.9.1 | Evidence that would decide |
| --- | --- | --- | --- | --- |
| Input | Existing receiver and checked map | SDK symbols identified | Eight virtual codes match SDK | One active receiver, all 56 chords, physical-layer and application exception traces, no lost key-ups |
| Fixed banks and fallback | Current source and live two-bank mapping | Global 1–20 supported, internal `0` and `soloN` require remapping | Global mode and ordered preferences are promising | 1–20 remain stable when docking, lid changes, same-name monitors and reversed order |
| Local insertion | Prior three-window success. Multiple commands and changed join semantics | Guarded tree repair. Smart split uses frame centers | Aspect option plus leaf preselection | [Same frames, different pointer halves](evidence/splits.json), saved versus explicit anchor, correct ancestry, sizes, constrained apps, concurrent arrival and departure |
| Solo, fullscreen and floats | Current script stash and local fullscreen | Arrival can exit fullscreen in synchronization path | Rules and available layouts need a specific trial | Preserve unrelated trees and original flags, survive sibling death and new arrivals, do not pull focus back |
| Identity and verification | Default ID join worked here, native tabs change mapping | Session-scoped tree membership and pending AX ledger | Transaction tags, alias fixes, native Spaces and claims | Reuse, hidden apps, scrapped elements, stalled AX, remote stream and reconnect |
| State delivery | Subscription and formatted CLI, measured subprocess tails | Structured selectors and newest-buffered events | Mach client, selectors and subscriptions | Can a subscriber detect stale state, recover from a gap and avoid contradictory snapshots? |
| Distribution | MIT, installed signer lacks Apple Team ID, non-notarized channel | GPL-2.0-only, release advertises signing, development snapshot build | Apache-2.0 plus Glide, Rust/native dependencies | Qualified update, consent continuity, tested rollback and sustainable terms |
| Actual trials | Prior live smoke, read-only observations and fake-client race | Source only | Source only | Only a disposable, single-WM trial can establish comparative reliability |

**Order of investigation, not selection.** Establish measurement against the installed build first. Test OmniWM's guarded tree and automation claims for their potential to remove multiple helpers. Test Rift particularly if global placement, claims, AX compatibility or native Space interaction is a blocker. For B, an AeroSpace fork is the lowest semantic jump for instrumentation. A Rift fork imports a second language and OS integration model. An OmniWM fork has the broadest inherited product and GPL commitment. FlashSpace fails the per-window requirement in source. omacosy and Hammerspoon are useful references for integration mechanisms, with separate policy and authority models.

## Reversibility and commitments

| Decision | Reversibility | Keep an exit |
| --- | --- | --- |
| Read-only snapshot, event diagnostics, pure planner, conditional policies | High | Keep synthetic traces and thin adapters. No persistent desktop ownership |
| CLI naming, internal schemas and projection formats | High until external consumers depend on them | Version examples, avoid public compatibility promises, require review before freezing |
| Replace one widget, use a declarative model, adopt a different session protocol | Medium | Preserve data provider boundaries, old bar config and direct Yazi path |
| Take over shortcuts, application launches, file handlers or login items | Medium to low | Record exact prior defaults, single-writer handover, independent escape, reversible trial on the target machine |
| Durable IDs tied to a vendor, executable widget API, broad grants or a shared permanent database | Low | Keep internal IDs, short leases, migrations and export. Defer scripting and stable third-party schemas |
| Maintained fork, copied copyleft code or source redistribution | Low | Review exact license and notices first. Keep a patch inventory, no accidental source mixing, budget updates and sunset |
| Own WM executor, driver, privileged service or universal UI automation | Low | Require a demonstrated blocker, least privilege, explicit maintenance owner, independent recovery and OS upgrade qualification |
| Remove old tools and data | Potentially irreversible | Separate disablement, export, observation and explicit disposal. Never equate removal of wrappers with deletion of browser profiles |

The decision today can be as small as approving a read-only product with two equally useful consumers. It does not imply choosing a process topology, scripting language, release channel, authority profile, native WM or shell cutover.
